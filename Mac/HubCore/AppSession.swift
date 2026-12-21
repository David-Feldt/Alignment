import Foundation

public enum Device: String, Codable, CaseIterable, Sendable {
    case mac, iphone
    public var label: String { self == .mac ? "Mac" : "iPhone" }
}

public struct AppSession: Hashable, Sendable {
    public var device: Device
    public var app: String
    public var start: Date
    public var end: Date

    public init(device: Device, app: String, start: Date, end: Date) {
        self.device = device
        self.app = app
        self.start = start
        self.end = end
    }

    public var interval: DateInterval { DateInterval(start: start, end: max(start, end)) }
}
