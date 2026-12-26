import CryptoKit
import Foundation
import Security

/// Where the phone and the Mac leave each other their newest message when they
/// aren't awake together: an optional small service on a machine that's always
/// on, `scripts/alignment-mailbox.py`. It only ever holds sealed messages.
public struct HubMailbox: Sendable {
    public enum Slot: String, Sendable {
        /// A `HubUpload`, written by the phone.
        case phone
        /// A `HubReply`, written by the Mac.
        case mac
    }

    private let base: URL
    private let key: SymmetricKey

    public init(url: URL, key: HubKey) {
        self.key = SymmetricKey(data: key.data)
        // Which mailbox, known only to whoever has the pairing key.
        let name = Self.derive("mailbox name", from: self.key)
            .withUnsafeBytes { $0.map { String(format: "%02x", $0) }.joined() }
        base = url.appendingPathComponent(name)
    }

    /// HTTPS only, except to this machine for tests.
    public static func url(from text: String?) -> URL? {
        guard let text = text?.trimmingCharacters(in: .whitespacesAndNewlines), let url = URL(string: text),
              let host = url.host, !host.isEmpty, url.user == nil, url.query == nil, url.fragment == nil,
              url.scheme == "https" || (url.scheme == "http" && host == "127.0.0.1") else { return nil }
        return url
    }

    /// Each direction has its own key, so one side's message can't be passed
    /// off as the other's.
    private static func derive(_ purpose: String, from key: SymmetricKey) -> SymmetricKey {
        HKDF<SHA256>.deriveKey(inputKeyMaterial: key, info: Data("alignment \(purpose)".utf8), outputByteCount: 32)
    }

    public func reader(of slot: Slot) -> Reader {
        Reader(
            url: base.appendingPathComponent(slot.rawValue),
            key: Self.derive("mailbox \(slot.rawValue)", from: key).withUnsafeBytes { Data($0) }
        )
    }

    /// The newest message there, or nil if there has never been one.
    public func get<T: Decodable>(_ type: T.Type, from slot: Slot) async throws -> T? {
        try await reader(of: slot).latest(type)
    }

    public func put<T: Encodable>(_ message: T, in slot: Slot) async throws {
        let reader = reader(of: slot)
        let packed = try (HubCoding.encode(message) as NSData).compressed(using: .zlib) as Data
        guard let sealed = try AES.GCM.seal(packed, using: SymmetricKey(data: reader.key)).combined else { throw HubError.mailbox }
        var request = URLRequest(url: reader.url)
        request.httpMethod = "PUT"
        request.httpBody = sealed
        guard try await Self.send(request).status == 204 else { throw HubError.mailbox }
    }

    /// Opens one side's messages and nothing else. The widget gets this rather
    /// than the pairing key.
    public struct Reader: Codable, Equatable, Sendable {
        let url: URL
        let key: Data

        public func latest<T: Decodable>(_ type: T.Type) async throws -> T? {
            let (data, status) = try await HubMailbox.send(URLRequest(url: url))
            if status == 404 { return nil }
            guard status == 200 else { throw HubError.mailbox }
            let packed = try AES.GCM.open(AES.GCM.SealedBox(combined: data), using: SymmetricKey(data: key))
            return try HubCoding.decode(type, from: (packed as NSData).decompressed(using: .zlib) as Data)
        }
    }

    private static let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 8
        configuration.timeoutIntervalForResource = 20
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        return URLSession(configuration: configuration)
    }()

    private static func send(_ request: URLRequest) async throws -> (data: Data, status: Int) {
        do {
            let (data, response) = try await session.data(for: request)
            return (data, (response as? HTTPURLResponse)?.statusCode ?? 0)
        } catch {
            throw HubError.mailbox
        }
    }
}

/// What the widget needs to read the Mac's messages itself, in the Keychain
/// where only the apps in the App Group can see it.
public enum WidgetMailbox {
    private static let query: [CFString: Any] = [
        kSecClass: kSecClassGenericPassword,
        kSecAttrService: AppIdentity.base + ".widget",
        kSecAttrAccount: "mailbox-reader",
        kSecAttrAccessGroup: AppIdentity.appGroup,
        kSecUseDataProtectionKeychain: true,
    ]

    public static func load() -> HubMailbox.Reader? {
        var result: CFTypeRef?
        let request = query.merging([kSecReturnData: true]) { $1 }
        guard SecItemCopyMatching(request as CFDictionary, &result) == errSecSuccess, let data = result as? Data else { return nil }
        return try? JSONDecoder().decode(HubMailbox.Reader.self, from: data)
    }

    static func save(_ reader: HubMailbox.Reader?) {
        guard reader != load() else { return }
        SecItemDelete(query as CFDictionary)
        guard let reader, let data = try? JSONEncoder().encode(reader) else { return }
        SecItemAdd(query.merging([
            kSecValueData: data,
            kSecAttrAccessible: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
        ]) { $1 } as CFDictionary, nil)
    }
}
