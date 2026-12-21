import Foundation
import HubCore

// On the Mac, Claude starts this with no arguments and it reads the Hub's own
// database. On a server, it reads a copy the Hub sent:
//
//   AlignmentMCP --read-only --data /path/to/folder/with/hub.sqlite
//
// See SERVER.md.
#if os(Linux)
// Foundation stops the process outright if it has no time zone data.
if !FileManager.default.fileExists(atPath: "/usr/share/zoneinfo") {
    FileHandle.standardError.write(Data("This machine has no time zone data. On Ubuntu: sudo apt install tzdata\n".utf8))
    exit(1)
}
#endif
var arguments = CommandLine.arguments.dropFirst()
var readOnly = false
#if !os(macOS)
readOnly = true  // Elsewhere there is only ever a copy.
#endif
var directory = HubStore.defaultDirectory
while let argument = arguments.popFirst() {
    switch argument {
    case "--read-only": readOnly = true
    case "--data":
        guard let path = arguments.popFirst() else { fail("--data needs a folder.") }
        directory = URL(fileURLWithPath: (path as NSString).expandingTildeInPath)
    default: fail("Unknown argument \(argument). Use --read-only and --data FOLDER.")
    }
}

guard readOnly else {
    do {
        MCPServer(store: try HubStore(directory: directory)).run()
    } catch {
        fail("Couldn't open Alignment Hub's data in \(directory.path): \(error.localizedDescription)")
    }
    exit(0)
}

// A copy is replaced every 15 minutes or so, and a conversation can outlast
// that, so each request checks for a newer one first.
let file = directory.appendingPathComponent("hub.sqlite")
var opened: (server: MCPServer, modified: Date?)?

func modified() -> Date? {
    (try? FileManager.default.attributesOfItem(atPath: file.path))?[.modificationDate] as? Date
}

func server() throws -> MCPServer {
    let stamp = modified()
    if let opened, opened.modified == stamp { return opened.server }
    let store = try HubStore(directory: directory, readOnly: true)
    // Days are the user's days: read in the Mac's time zone, not this machine's.
    if let identifier = store.value(.timeZone) {
        guard let zone = TimeZone(identifier: identifier) else {
            fail("This machine doesn't know the time zone \(identifier). On Ubuntu: sudo apt install tzdata")
        }
        setenv("TZ", zone.identifier, 1)
        NSTimeZone.default = zone
    }
    Report.copiedNames = store.snapshotAppNames
    let server = MCPServer(store: store, readOnly: true)
    opened = (server, stamp)
    return server
}

do { _ = try server() } catch {
    fail("Couldn't open the copy of Alignment Hub's data in \(directory.path): \(error.localizedDescription)")
}
while let line = readLine() {
    guard !line.isEmpty, let reply = (try? server())?.handle(Data(line.utf8)) else { continue }
    FileHandle.standardOutput.write(reply + Data("\n".utf8))
}

func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data((message + "\n").utf8))
    exit(1)
}
