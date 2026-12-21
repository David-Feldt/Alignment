import Foundation
#if canImport(HealthKit)
import HealthKit
#endif
#if canImport(UIKit)
import UIKit
#endif

/// HealthKit-backed sleep / steps / active minutes / heart rate. This is the
/// iOS counterpart to Health Connect on Android — and unlike screen time, it's
/// a first-class source here.
public final class HealthService: @unchecked Sendable {
    public static let shared = HealthService()

    #if canImport(HealthKit)
    private let store = HKHealthStore()

    private var readTypes: Set<HKObjectType> {
        var types: Set<HKObjectType> = []
        if let sleep = HKObjectType.categoryType(forIdentifier: .sleepAnalysis) { types.insert(sleep) }
        if let steps = HKObjectType.quantityType(forIdentifier: .stepCount) { types.insert(steps) }
        if let exercise = HKObjectType.quantityType(forIdentifier: .appleExerciseTime) { types.insert(exercise) }
        if let heartRate = HKObjectType.quantityType(forIdentifier: .heartRate) { types.insert(heartRate) }
        return types
    }
    #endif

    private(set) public var isConnected = false

    public init() {}

    /// `interactive: false` probes existing authorization without prompting, so
    /// launch never yanks the user into a permission sheet.
    @discardableResult
    public func connect(interactive: Bool = true) async -> Bool {
        #if canImport(HealthKit)
        guard HKHealthStore.isHealthDataAvailable() else {
            isConnected = false
            return false
        }
        if !interactive {
            isConnected = await hasBeenAsked()
            return isConnected
        }
        do {
            try await store.requestAuthorization(toShare: [], read: readTypes)
            isConnected = await hasBeenAsked()
            return isConnected
        } catch {
            isConnected = false
            return false
        }
        #else
        return false
        #endif
    }

    public func snapshot(for date: Date) async -> HealthSnapshot? {
        #if canImport(HealthKit)
        guard isConnected else {
            return debugFallback { MockData.health(for: date) }
        }
        async let sleep = sleepSegments(for: date)
        async let steps = sum(.stepCount, unit: .count(), on: date)
        async let exercise = sum(.appleExerciseTime, unit: .minute(), on: date)
        async let heartRate = average(.heartRate, unit: HKUnit.count().unitDivided(by: .minute()), on: date)

        let night = SleepMath.nightlySleep(from: await sleep, for: date)

        return HealthSnapshot(
            date: date,
            sleepHours: night.hours,
            steps: await steps.map { Int($0) },
            activeMinutes: await exercise.map { Int($0) },
            heartRateAvg: await heartRate.map { ($0 * 10).rounded() / 10 },
            sleepSegments: night.segments.isEmpty ? nil : night.segments
        )
        #else
        return debugFallback { MockData.health(for: date) }
        #endif
    }

    public func openSettings() {
        #if canImport(UIKit) && os(iOS)
        guard let url = URL(string: UIApplication.openSettingsURLString) else { return }
        Task { @MainActor in
            UIApplication.shared.open(url)
        }
        #endif
    }

    #if canImport(HealthKit)
    /// HealthKit deliberately never reveals whether a *read* was granted —
    /// that would leak the absence of data. What it will say is whether asking
    /// again would show a prompt, so "we've asked" is the strongest signal
    /// available, and it's the right one: a user who granted access but has no
    /// step samples yet is connected, not disconnected.
    private func hasBeenAsked() async -> Bool {
        await withCheckedContinuation { continuation in
            store.getRequestStatusForAuthorization(toShare: [], read: readTypes) { status, _ in
                continuation.resume(returning: status == .unnecessary)
            }
        }
    }

    private func sleepSegments(for date: Date) async -> [SleepSegment] {
        guard let type = HKObjectType.categoryType(forIdentifier: .sleepAnalysis) else { return [] }
        let window = SleepMath.window(for: date)
        // No `.strictStartDate`: a night that began before the window still
        // counts for the part inside it, and SleepMath clips the overhang.
        let predicate = HKQuery.predicateForSamples(withStart: window.start, end: window.end)

        return await withCheckedContinuation { continuation in
            let query = HKSampleQuery(
                sampleType: type,
                predicate: predicate,
                limit: HKObjectQueryNoLimit,
                sortDescriptors: [NSSortDescriptor(key: HKSampleSortIdentifierStartDate, ascending: true)]
            ) { _, samples, _ in
                let segments = (samples as? [HKCategorySample] ?? []).compactMap(Self.mapSleep)
                continuation.resume(returning: segments)
            }
            store.execute(query)
        }
    }

    private static func mapSleep(_ sample: HKCategorySample) -> SleepSegment? {
        guard let stage = SleepMath.stage(forSleepAnalysisValue: sample.value) else { return nil }
        return SleepSegment(start: sample.startDate, end: sample.endDate, stage: stage)
    }

    private func sum(_ identifier: HKQuantityTypeIdentifier, unit: HKUnit, on date: Date) async -> Double? {
        await statistic(identifier, unit: unit, on: date, options: .cumulativeSum) { $0.sumQuantity() }
    }

    private func average(_ identifier: HKQuantityTypeIdentifier, unit: HKUnit, on date: Date) async -> Double? {
        await statistic(identifier, unit: unit, on: date, options: .discreteAverage) { $0.averageQuantity() }
    }

    private func statistic(
        _ identifier: HKQuantityTypeIdentifier,
        unit: HKUnit,
        on date: Date,
        options: HKStatisticsOptions,
        extract: @escaping (HKStatistics) -> HKQuantity?
    ) async -> Double? {
        guard let type = HKObjectType.quantityType(forIdentifier: identifier) else { return nil }
        let day = DateKey.dayInterval(for: date)
        let predicate = HKQuery.predicateForSamples(
            withStart: day.start,
            end: day.end,
            options: .strictStartDate
        )

        return await withCheckedContinuation { continuation in
            let query = HKStatisticsQuery(
                quantityType: type,
                quantitySamplePredicate: predicate,
                options: options
            ) { _, statistics, _ in
                guard let statistics, let quantity = extract(statistics) else {
                    continuation.resume(returning: nil)
                    return
                }
                continuation.resume(returning: quantity.doubleValue(for: unit))
            }
            store.execute(query)
        }
    }
    #endif

    private func debugFallback<T>(_ make: () -> T) -> T? {
        #if DEBUG && targetEnvironment(simulator)
        return make()
        #else
        return nil
        #endif
    }
}
