import AlignmentKit
import Foundation

/// Sends a read-only copy of the database to another machine that serves MCP,
/// so assistants can read it while this Mac is off. See SERVER.md.
///
/// Off until a destination is set, in rsync's form:
///
///   defaults write <hub bundle id> server_copy_destination "user@server:alignment/"
public enum ServerCopy {
    public static var destination: String? {
        let text = UserDefaults.standard.string(forKey: "server_copy_destination")?.trimmingCharacters(in: .whitespaces)
        return text?.isEmpty == false ? text : nil
    }

    static var file: URL { HubStore.defaultDirectory.appendingPathComponent("Server copy/hub.sqlite") }

    /// Saves its outcome as `lastSnapshot` or `snapshotProblem`.
    public static func send(_ store: HubStore, purposeOverrides: [String: String]) async {
        guard let destination else { return }
        do {
            try FileManager.default.createDirectory(
                at: file.deletingLastPathComponent(), withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700]
            )
            let apps = try store.db.run("SELECT DISTINCT app FROM session").compactMap { $0["app"] as? String }
            let names = Dictionary(uniqueKeysWithValues: apps.compactMap { app -> (String, String)? in
                let name = Report.name(app)
                return name == app ? nil : (app, name)
            })
            try store.writeSnapshot(to: file, appNames: names, purposeOverrides: purposeOverrides)
            try await rsync(file, to: destination)
            try store.setValue(String(Date().timeIntervalSince1970), for: .lastSnapshot)
            try store.setValue(nil, for: .snapshotProblem)
        } catch {
            try? store.setValue("Couldn't send the copy to \(destination): \(error.localizedDescription)", for: .snapshotProblem)
        }
    }

    struct Failed: LocalizedError {
        let errorDescription: String?
    }

    /// rsync writes to a temporary file and renames it, so the server never
    /// reads half a copy. No prompts: a key or Tailscale SSH must let it in.
    private static func rsync(_ file: URL, to destination: String) async throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/rsync")
        process.arguments = [
            "-t", "-e", "ssh -o BatchMode=yes -o ConnectTimeout=15 -o StrictHostKeyChecking=accept-new",
            file.path, destination,
        ]
        let errors = Pipe()
        process.standardError = errors
        process.standardOutput = FileHandle.nullDevice
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            process.terminationHandler = { process in
                guard process.terminationStatus != 0 else { return continuation.resume() }
                let text = String(decoding: errors.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                continuation.resume(throwing: Failed(errorDescription: text.isEmpty ? "rsync exited with \(process.terminationStatus)" : text))
            }
            do { try process.run() } catch { continuation.resume(throwing: error) }
        }
    }
}
