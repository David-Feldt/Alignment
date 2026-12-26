import CryptoKit
import Foundation
import Network

public enum HubError: LocalizedError {
    case badKey, badAddress, unreachable, tooLarge, closed, mailbox

    public var errorDescription: String? {
        switch self {
        case .badKey: return "That isn't a pairing key. Copy it again from Alignment Hub on your Mac."
        case .badAddress: return "Enter a hostname or IPv4 address without a URL, port, or spaces."
        case .unreachable: return "Couldn't reach your Mac. Check that Alignment Hub is running, the Mac is awake, and the pairing key matches. For a saved Mac address, connect Tailscale on both devices; otherwise use the same Wi-Fi."
        case .mailbox: return "Couldn't reach your Mac, or the mailbox it uses when it's away. Check that Tailscale is on."
        case .tooLarge, .closed: return "The connection to your Mac was interrupted."
        }
    }
}

/// The pairing secret: 256 random bits, as text that survives copy and paste.
public struct HubKey: Equatable, Sendable {
    static let prefix = "alignment-"
    public let data: Data

    public init() {
        data = SymmetricKey(size: .bits256).withUnsafeBytes { Data($0) }
    }

    public init?(text: String) {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard text.hasPrefix(Self.prefix),
              let data = Data(base64Encoded: String(text.dropFirst(Self.prefix.count))),
              data.count == 32 else { return nil }
        self.data = data
    }

    public var text: String { Self.prefix + data.base64EncodedString() }
}

/// One length-prefixed JSON request and reply over TLS, on the local network.
/// The pairing key is the TLS pre-shared key, so a device without it can't
/// finish the handshake, let alone read or send anything.
public enum HubTransport {
    public static let syncPort: UInt16 = 43187

    /// Empty uses Bonjour. A saved host connects directly, including over Tailscale.
    public static func normalizedHost(_ text: String) throws -> String {
        let host = text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard host.isEmpty || (host.count <= 253 && host.split(separator: ".", omittingEmptySubsequences: false).allSatisfy { label in
            !label.isEmpty && label.count <= 63 && label.first != "-" && label.last != "-"
                && label.utf8.allSatisfy { (97...122).contains($0) || (48...57).contains($0) || $0 == 45 }
        }) else { throw HubError.badAddress }
        return host
    }

    public static func endpoint(host: String) throws -> NWEndpoint {
        let host = try normalizedHost(host)
        return host.isEmpty
            ? .service(name: serviceName, type: serviceType, domain: "local.", interface: nil)
            : .hostPort(host: NWEndpoint.Host(host), port: NWEndpoint.Port(rawValue: syncPort)!)
    }

    /// Everywhere the Mac might be: the saved address, and on this Wi-Fi.
    public static func endpoints(host: String) throws -> [NWEndpoint] {
        let saved = try endpoint(host: host), nearby = try endpoint(host: "")
        return saved == nearby ? [nearby] : [saved, nearby]
    }

    public static let serviceType = "_alignment-hub._tcp"
    public static let serviceName = "Alignment Hub"
    static let maxBytes = 32 * 1024 * 1024
    private static let queue = DispatchQueue(label: "alignment.hub")

    public static func parameters(key: HubKey) -> NWParameters {
        let tls = NWProtocolTLS.Options()
        let options = tls.securityProtocolOptions
        let identity = Data("alignment".utf8)
        sec_protocol_options_add_pre_shared_key(
            options,
            key.data.withUnsafeBytes { DispatchData(bytes: $0) } as __DispatchData,
            identity.withUnsafeBytes { DispatchData(bytes: $0) } as __DispatchData
        )
        sec_protocol_options_append_tls_ciphersuite(
            options, tls_ciphersuite_t(rawValue: UInt16(TLS_PSK_WITH_AES_128_GCM_SHA256))!
        )
        // Network.framework only supports external pre-shared keys on TLS 1.2.
        sec_protocol_options_set_min_tls_protocol_version(options, .TLSv12)
        sec_protocol_options_set_max_tls_protocol_version(options, .TLSv12)
        return NWParameters(tls: tls)
    }

    public static func send(
        _ upload: HubUpload,
        key: HubKey,
        to endpoint: NWEndpoint = .service(name: serviceName, type: serviceType, domain: "local.", interface: nil),
        timeout: TimeInterval = 15
    ) async throws -> HubReply {
        try await send(upload, key: key, to: [endpoint], connectTimeout: timeout, timeout: timeout)
    }

    /// Tries every endpoint at once and uses the first to finish the handshake,
    /// which only the paired Mac can.
    public static func send(
        _ upload: HubUpload, key: HubKey, to endpoints: [NWEndpoint],
        connectTimeout: TimeInterval = 5, timeout: TimeInterval = 15
    ) async throws -> HubReply {
        let connection = try await connect(to: endpoints, key: key, timeout: connectTimeout)
        // Cancelling makes whichever step is waiting fail.
        let deadline = DispatchWorkItem { connection.cancel() }
        queue.asyncAfter(deadline: .now() + timeout, execute: deadline)
        defer {
            deadline.cancel()
            connection.cancel()
        }
        try await write(HubCoding.encode(upload), to: connection)
        return try HubCoding.decode(HubReply.self, from: await read(from: connection))
    }

    /// Only touched on `queue`.
    private final class Race: @unchecked Sendable {
        var continuation: CheckedContinuation<NWConnection, Error>?
        var remaining: Int
        init(_ continuation: CheckedContinuation<NWConnection, Error>, remaining: Int) {
            self.continuation = continuation
            self.remaining = remaining
        }
    }

    private static func connect(to endpoints: [NWEndpoint], key: HubKey, timeout: TimeInterval) async throws -> NWConnection {
        guard !endpoints.isEmpty else { throw HubError.unreachable }
        let connections = endpoints.map { NWConnection(to: $0, using: parameters(key: key)) }
        return try await withCheckedThrowingContinuation { continuation in
            let race = Race(continuation, remaining: connections.count)
            for connection in connections {
                connection.stateUpdateHandler = { state in
                    switch state {
                    case .ready:
                        connection.stateUpdateHandler = nil
                        guard let winner = race.continuation else { return connection.cancel() }
                        race.continuation = nil
                        for other in connections where other !== connection { other.cancel() }
                        winner.resume(returning: connection)
                    case .failed, .cancelled:
                        connection.stateUpdateHandler = nil
                        connection.cancel()
                        race.remaining -= 1
                        guard race.remaining == 0 else { return }
                        race.continuation?.resume(throwing: HubError.unreachable)
                        race.continuation = nil
                    default:
                        break  // `.waiting` may still recover before the deadline
                    }
                }
                connection.start(queue: queue)
            }
            queue.asyncAfter(deadline: .now() + timeout) {
                guard race.continuation != nil else { return }
                connections.forEach { $0.cancel() }
            }
        }
    }

    /// Answers one request on an accepted connection.
    public static func serve(_ connection: NWConnection, handler: @Sendable (HubUpload) throws -> HubReply) async throws {
        let deadline = DispatchWorkItem { connection.cancel() }
        queue.asyncAfter(deadline: .now() + 30, execute: deadline)
        defer { deadline.cancel() }
        do {
            try await start(connection)
            let upload = try HubCoding.decode(HubUpload.self, from: await read(from: connection))
            try await write(HubCoding.encode(handler(upload)), to: connection)
            // Wait for the phone to hang up, so the reply isn't cut off.
            _ = try? await receive(1, from: connection)
            connection.cancel()
        } catch {
            connection.cancel()
            throw error
        }
    }

    private static func start(_ connection: NWConnection) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            connection.stateUpdateHandler = { state in
                switch state {
                case .ready:
                    connection.stateUpdateHandler = nil  // resume only once
                    continuation.resume()
                case .failed, .cancelled:
                    connection.stateUpdateHandler = nil  // resume only once
                    continuation.resume(throwing: HubError.unreachable)
                default:
                    break  // `.waiting` may still recover before the deadline
                }
            }
            connection.start(queue: queue)
        }
    }

    private static func write(_ data: Data, to connection: NWConnection) async throws {
        guard data.count <= maxBytes else { throw HubError.tooLarge }
        var length = UInt32(data.count).bigEndian
        let frame = Data(bytes: &length, count: 4) + data
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            connection.send(content: frame, completion: .contentProcessed { error in
                if let error { continuation.resume(throwing: error) } else { continuation.resume() }
            })
        }
    }

    private static func read(from connection: NWConnection) async throws -> Data {
        let header = try await receive(4, from: connection)
        let length = header.reduce(0) { $0 << 8 | Int($1) }
        guard length > 0, length <= maxBytes else { throw HubError.tooLarge }
        return try await receive(length, from: connection)
    }

    private static func receive(_ count: Int, from connection: NWConnection) async throws -> Data {
        try await withCheckedThrowingContinuation { continuation in
            connection.receive(minimumIncompleteLength: count, maximumLength: count) { data, _, _, error in
                if let data, data.count == count {
                    continuation.resume(returning: data)
                } else {
                    continuation.resume(throwing: error ?? HubError.closed)
                }
            }
        }
    }
}
