import AlignmentKit
import Foundation

/// Copies app sessions out of Apple's stores, which forget after about four
/// weeks. Read-only there, and needs Full Disk Access.
public struct Collector: Sendable {
    let library: URL

    public init(library: URL = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library")) {
        self.library = library
    }

    private var knowledge: URL { library.appendingPathComponent("Application Support/Knowledge/knowledgeC.db") }
    private var remote: URL { library.appendingPathComponent("Biome/streams/restricted/App.InFocus/remote") }

    public var hasAccess: Bool {
        (try? FileManager.default.contentsOfDirectory(atPath: remote.path)) != nil
            && (try? FileHandle(forReadingFrom: knowledge).close()) != nil
    }

    /// Each source is independent: one breaking in a macOS update doesn't stop
    /// the other. Returns what went wrong, if anything.
    @discardableResult
    public func collect(into store: HubStore, now: Date = Date()) -> String? {
        var problems: [String] = []
        do {
            try store.save(macSessions(), from: "mac")
        } catch {
            problems.append("Mac: \(error.localizedDescription)")
        }
        do {
            for device in try FileManager.default.contentsOfDirectory(at: remote, includingPropertiesForKeys: nil)
            where device.hasDirectoryPath {
                let events = try phoneEvents(in: device)
                guard let first = events.map(\.time).min() else { continue }
                try store.save(Biome.sessions(from: events), from: device.lastPathComponent, replacingSince: first)
            }
        } catch {
            problems.append("iPhone: \(error.localizedDescription)")
        }
        let problem = problems.isEmpty ? nil : problems.joined(separator: "\n")
        try? store.setValue(problem, for: .collectProblem)
        if problem == nil { try? store.setValue(String(now.timeIntervalSince1970), for: .lastCollect) }
        return problem
    }

    /// `/app/usage` leaves out the lock screen and never overlaps, where the
    /// Mac's own App.InFocus stream counts a locked Mac as hours of use.
    func macSessions() throws -> [AppSession] {
        try Database(url: knowledge, readOnly: true).run("""
            SELECT ZVALUESTRING AS app, CAST(ZSTARTDATE AS REAL) AS s, CAST(ZENDDATE AS REAL) AS e
            FROM ZOBJECT
            WHERE ZSTREAMNAME = '/app/usage' AND ZENDDATE > ZSTARTDATE AND ZVALUESTRING IS NOT NULL
            """).compactMap { row in
            guard let app = row["app"] as? String, let start = row["s"] as? Double, let end = row["e"] as? Double
            else { return nil }
            return AppSession(
                device: .mac, app: app,
                start: Date(timeIntervalSinceReferenceDate: start), end: Date(timeIntervalSinceReferenceDate: end)
            )
        }
    }

    private func phoneEvents(in directory: URL) throws -> [Biome.FocusEvent] {
        try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
            .filter { Int($0.lastPathComponent) != nil }  // skips "tombstone" and "lock"
            .flatMap { try Biome.events(in: Data(contentsOf: $0)) }
    }
}
