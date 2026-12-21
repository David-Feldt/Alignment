import Foundation

/// Reads Apple's `App.InFocus` Biome stream, where iCloud leaves the iPhone's
/// app opens and closes when Screen Time's Share Across Devices is on.
///
/// The format is undocumented (worked out on macOS 27), so every read is
/// bounds-checked and anything unexpected throws rather than guesses.
public enum Biome {
    public struct FocusEvent: Hashable, Sendable {
        public let time: Date
        public let app: String
        public let isOpening: Bool

        public init(time: Date, app: String, isOpening: Bool) {
            self.time = time
            self.app = app
            self.isOpening = isOpening
        }
    }

    public struct Unreadable: LocalizedError {
        public var errorDescription: String? { "Apple's app usage files aren't in the format Alignment Hub knows." }
    }

    /// A SEGB v2 file: a 32-byte header, records (8-byte header + protobuf,
    /// padded to 4 bytes), and a trailer of 16-byte entries giving each
    /// record's end offset and state. State 1 is live; others are deleted.
    public static func events(in file: Data) throws -> [FocusEvent] {
        let bytes = [UInt8](file)
        guard bytes.count >= 32, Array(bytes[0..<4]) == Array("SEGB".utf8) else { throw Unreadable() }
        let count = Int(int32(bytes, 4))
        guard count >= 0, 32 + count * 16 <= bytes.count else { throw Unreadable() }

        let entries = (0..<count)
            .map { index -> (end: Int, state: Int32) in
                let at = bytes.count - 16 * (index + 1)
                return (Int(int32(bytes, at)), int32(bytes, at + 4))
            }
            .sorted { $0.end < $1.end }

        var events: [FocusEvent] = []
        var start = 0
        for entry in entries {
            defer { start = (entry.end + 3) & ~3 }
            guard entry.state == 1 else { continue }
            let lower = 32 + start + 8, upper = 32 + entry.end
            guard lower <= upper, upper <= bytes.count else { throw Unreadable() }
            events.append(try event(bytes[lower..<upper]))
        }
        return events
    }

    /// Opens and closes into sessions. Only one app is in front at a time, so
    /// an open also ends whatever was there. An app still open is left out
    /// until it closes.
    public static func sessions(from events: [FocusEvent]) -> [AppSession] {
        var sessions: [AppSession] = []
        var current: FocusEvent?
        // At the same instant, the close comes before the next open.
        let ordered = Set(events).sorted { $0.time == $1.time ? !$0.isOpening && $1.isOpening : $0.time < $1.time }
        for event in ordered {
            if let open = current, event.isOpening || event.app == open.app {
                if event.time > open.time, !isSystemChrome(open.app) {
                    sessions.append(AppSession(device: .iphone, app: open.app, start: open.time, end: event.time))
                }
                current = nil
            }
            if event.isOpening { current = event }
        }
        return sessions
    }

    /// Lock screen, home screen and the like, which report focus but aren't use.
    static func isSystemChrome(_ app: String) -> Bool {
        app.hasPrefix("com.apple.springboard") || [
            "com.apple.SleepLockScreen", "com.apple.control-center", "com.apple.ClockAngel",
        ].contains(app)
    }

    // MARK: - Protobuf

    /// Field 3: opening or closing. 4: time. 6: bundle id.
    private static func event(_ bytes: ArraySlice<UInt8>) throws -> FocusEvent {
        var rest = bytes
        var time: Double?, app: String?, opening = false
        while !rest.isEmpty {
            let key = try varint(&rest)
            switch key & 7 {
            case 0:
                let value = try varint(&rest)
                if key >> 3 == 3 { opening = value == 1 }
            case 1:
                let raw = try take(8, &rest)
                if key >> 3 == 4 {
                    time = Double(bitPattern: raw.reversed().reduce(0) { $0 << 8 | UInt64($1) })
                }
            case 2:
                let length = try varint(&rest)
                guard length <= UInt64(rest.count) else { throw Unreadable() }
                let raw = try take(Int(length), &rest)
                if key >> 3 == 6 { app = String(decoding: raw, as: UTF8.self) }
            case 5: _ = try take(4, &rest)
            default: throw Unreadable()
            }
        }
        guard let time, time.isFinite, let app, !app.isEmpty else { throw Unreadable() }
        return FocusEvent(time: Date(timeIntervalSinceReferenceDate: time), app: app, isOpening: opening)
    }

    private static func varint(_ bytes: inout ArraySlice<UInt8>) throws -> UInt64 {
        var value: UInt64 = 0
        for shift in stride(from: UInt64(0), to: 64, by: 7) {
            guard let byte = bytes.popFirst() else { throw Unreadable() }
            value |= UInt64(byte & 0x7F) << shift
            if byte < 0x80 { return value }
        }
        throw Unreadable()
    }

    private static func take(_ count: Int, _ bytes: inout ArraySlice<UInt8>) throws -> ArraySlice<UInt8> {
        guard bytes.count >= count else { throw Unreadable() }
        defer { bytes = bytes.dropFirst(count) }
        return bytes.prefix(count)
    }

    private static func int32(_ bytes: [UInt8], _ at: Int) -> Int32 {
        Int32(bitPattern: (0..<4).reduce(0) { $0 | UInt32(bytes[at + $1]) << UInt32(8 * $1) })
    }
}
