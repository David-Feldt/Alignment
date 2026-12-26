import Foundation
import Network

/// One sync: straight to the Mac if it answers, or else through the mailbox.
///
/// Both carry the same messages. Each upload is the phone's whole state and the
/// Mac repeats its changes until they're confirmed, so only the newest message
/// each way matters, and their sequence numbers say which that is.
@MainActor
struct HubExchange {
    let storage: StorageService
    let key: HubKey
    let endpoints: [NWEndpoint]
    /// Long enough for Tailscale to wake, short enough to leave a background
    /// refresh time for the mailbox.
    var connectTimeout: TimeInterval = 5
    let makeUpload: () async -> HubUpload
    /// Still paired with the same key; checked after anything slow.
    var isCurrent: () -> Bool = { true }
    /// The Mac's changes were made here.
    var didChange: () -> Void = {}

    func run() async throws {
        do {
            try await direct()
        } catch {
            guard isCurrent(), let url = HubMailbox.url(from: storage.hubMailbox) else { throw error }
            try await mail(HubMailbox(url: url, key: key))
        }
    }

    private func direct(isConfirming: Bool = false) async throws {
        let upload = await nextUpload()
        let reply = try await HubTransport.send(upload, key: key, to: endpoints, connectTimeout: connectTimeout)
        guard isCurrent() else { return }
        confirm(upload.decisions, health: !upload.health.isEmpty)
        // The Mac ignores anything older still in the mailbox.
        storage.hubMailed = nil
        storage.hubMailbox = reply.mailbox
        // Sync once more so the Mac knows its changes landed. Best effort: if
        // this fails, the next sync tells it.
        if take(reply, asOf: Date()), !isConfirming { try? await direct(isConfirming: true) }
    }

    private func mail(_ mailbox: HubMailbox) async throws {
        // Read first, so what's sent already includes the Mac's changes.
        if let reply = try await mailbox.get(HubReply.self, from: .mac), isCurrent(),
           let sequence = reply.sequence, sequence > storage.hubReplySequence {
            if let mailed = storage.hubMailed, mailed.sequence == reply.acknowledged {
                confirm(mailed.decisions, health: mailed.hasHealth)
                storage.hubMailed = nil
            }
            _ = take(reply, asOf: reply.sentAt ?? Date())
        }
        let upload = await nextUpload()
        guard isCurrent() else { return }
        try await mailbox.put(upload, in: .phone)
        // Not confirmed until the Mac says it has read it.
        storage.hubMailed = HubMailed(
            sequence: upload.sequence ?? 0, decisions: upload.decisions, hasHealth: !upload.health.isEmpty
        )
    }

    private func nextUpload() async -> HubUpload {
        var upload = await makeUpload()
        upload.sequence = HubSequence.next(after: storage.hubUploadSequence)
        storage.hubUploadSequence = upload.sequence ?? 0
        return upload
    }

    /// The Mac has these, so they needn't be sent again.
    private func confirm(_ decisions: [String: Bool], health: Bool) {
        if health { storage.hubHasHealthHistory = true }
        // Keep an answer given while this was in flight for the next sync.
        storage.hubDecisions = storage.hubDecisions.filter { decisions[$0.key] == nil }
    }

    /// Returns whether the Mac had changes to make here.
    private func take(_ reply: HubReply, asOf date: Date) -> Bool {
        storage.hubReplySequence = reply.sequence ?? storage.hubReplySequence
        storage.hubProposals = reply.proposals.filter { storage.hubDecisions[$0.id] == nil }
        storage.lastHubSync = max(date, storage.lastHubSync ?? date)
        if let days = reply.days {
            // Newest from the Mac, keeping older days it no longer sends.
            let cutoff = DateKey.string(from: Calendar.current.date(byAdding: .day, value: -90, to: Date()) ?? Date())
            storage.hubDays = storage.hubDays.merging(days.map { ($0.day, $0) }) { $1 }.filter { $0.key >= cutoff }
        }
        guard storage.apply(reply.changes) else { return false }
        didChange()
        return true
    }
}

/// What was last left in the mailbox and not yet confirmed.
struct HubMailed: Codable, Equatable {
    var sequence: Int
    var decisions: [String: Bool]
    var hasHealth: Bool
}
