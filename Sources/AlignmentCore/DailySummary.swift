import Foundation

/// One block of a generated day plan. `startTime`/`endTime` are "HH:mm" clock
/// strings.
public struct ScheduleBlock: Codable, Hashable, Identifiable, Sendable {
    public let title: String
    public let startTime: String
    public let endTime: String
    public let category: String?
    public let goalId: String?
    public let isFromCalendar: Bool

    public var id: String { "\(title)|\(startTime)|\(endTime)" }

    public init(
        title: String,
        startTime: String,
        endTime: String,
        category: String? = nil,
        goalId: String? = nil,
        isFromCalendar: Bool = false
    ) {
        self.title = title
        self.startTime = startTime
        self.endTime = endTime
        self.category = category
        self.goalId = goalId
        self.isFromCalendar = isFromCalendar
    }
}
