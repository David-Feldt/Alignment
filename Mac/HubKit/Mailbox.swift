import AlignmentKit
import Foundation

/// The Mac's half of `HubMailbox`: after each collection it takes in what the
/// phone left, and leaves its newest reply. See SERVER.md.
///
/// Off until an address is set:
///
///   defaults write <hub bundle id> mailbox_url "https://server.example.ts.net:8443"
public enum Mailbox {
    public static var address: URL? { HubMailbox.url(from: UserDefaults.standard.string(forKey: "mailbox_url")) }

    /// Saves its outcome as `lastMailbox` or `mailboxProblem`. Returns whether
    /// the phone had left anything new.
    @discardableResult
    public static func sync(
        _ store: HubStore, key: HubKey, address: URL? = Mailbox.address, purpose: (String) -> ActivityPurpose
    ) async -> Bool {
        guard let address else { return false }
        let mailbox = HubMailbox(url: address, key: key)
        var tookUpload = false
        do {
            if let upload = try await mailbox.get(HubUpload.self, from: .phone) {
                tookUpload = try store.applyIfNewer(upload)
            }
            try await mailbox.put(reply(from: store, purpose: purpose, address: address), in: .mac)
            try store.setValue(String(Date().timeIntervalSince1970), for: .lastMailbox)
            try store.setValue(nil, for: .mailboxProblem)
        } catch {
            let reason = error is HubError ? "" : ": \(error.localizedDescription)"
            try? store.setValue("Couldn't use the mailbox at \(address.host ?? "")\(reason)", for: .mailboxProblem)
        }
        return tookUpload
    }

    /// What the phone gets, whichever way it asks.
    static func reply(from store: HubStore, purpose: (String) -> ActivityPurpose, address: URL?) throws -> HubReply {
        var reply = try store.reply()
        // Best effort: a day that can't be read shouldn't stop the sync.
        reply.days = try? Report(store).phoneDays(purpose: purpose)
        reply.mailbox = address?.absoluteString
        return reply
    }
}
