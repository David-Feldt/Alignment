import AlignmentKit
import Foundation
import Network

/// Listens for the paired iPhone on the local network.
public final class SyncServer: @unchecked Sendable {
    private let store: HubStore
    private let onChange: @Sendable (String?) -> Void
    private let purpose: @Sendable (String) -> ActivityPurpose
    /// Told to the phone, so there's nothing to set up there.
    private let mailbox: URL?
    private let queue = DispatchQueue(label: "alignment.hub.listener")
    private var listener: NWListener?

    /// `onChange` gets a problem to show, or nil after a good sync.
    /// `purpose` says which purpose the user gave an app, for the phone's colours.
    public init(
        store: HubStore, purpose: @escaping @Sendable (String) -> ActivityPurpose = { ActivityPurpose.suggested(for: $0) },
        mailbox: URL? = Mailbox.address,
        onChange: @escaping @Sendable (String?) -> Void
    ) {
        self.store = store
        self.purpose = purpose
        self.mailbox = mailbox
        self.onChange = onChange
    }

    /// The port, once listening, for tests.
    var port: NWEndpoint.Port? { listener?.port }

    public func start(key: HubKey, name: String = HubTransport.serviceName, port: NWEndpoint.Port = NWEndpoint.Port(rawValue: HubTransport.syncPort)!) throws {
        listener?.cancel()
        let listener = try NWListener(using: HubTransport.parameters(key: key), on: port)
        listener.service = NWListener.Service(name: name, type: HubTransport.serviceType)
        listener.newConnectionHandler = { [store, onChange, purpose, mailbox] connection in
            Task {
                do {
                    try await HubTransport.serve(connection) { upload in
                        _ = try store.apply(upload)
                        return try Mailbox.reply(from: store, purpose: purpose, address: mailbox)
                    }
                    onChange(nil)
                } catch is HubError {
                    // Someone without the key, or a phone that wandered off.
                } catch {
                    onChange("Couldn't save what the iPhone sent: \(error.localizedDescription)")
                }
            }
        }
        listener.stateUpdateHandler = { [onChange] state in
            switch state {
            case .failed(let error), .waiting(let error):
                onChange("Can't listen for the iPhone: \(error.localizedDescription)")
            default: break
            }
        }
        listener.start(queue: queue)
        self.listener = listener
    }

    public func stop() { listener?.cancel() }

    /// Read from a file only this user can open, next to the data it guards.
    public static func key(in directory: URL = HubStore.defaultDirectory, reset: Bool = false) throws -> HubKey {
        let url = directory.appendingPathComponent("pairing-key")
        if !reset, let text = try? String(contentsOf: url, encoding: .utf8), let key = HubKey(text: text) { return key }
        let key = HubKey()
        try? FileManager.default.removeItem(at: url)
        guard FileManager.default.createFile(
            atPath: url.path, contents: Data(key.text.utf8), attributes: [.posixPermissions: 0o600]
        ) else { throw CocoaError(.fileWriteUnknown) }
        return key
    }
}
