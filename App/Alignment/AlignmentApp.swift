import AlignmentKit
import BackgroundTasks
import SwiftUI

@main
struct AlignmentApp: App {
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            RootView()
                // The editorial theme is light-only (white paper, black ink);
                // in Dark Mode, system-coloured text would vanish into it.
                .preferredColorScheme(.light)
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .background { Self.scheduleSync() }
        }
        .backgroundTask(.appRefresh(HubSync.refreshTask)) {
            Self.scheduleSync()
            await HubSync.runInBackground()
        }
    }

    /// A request, not a promise: iOS picks the moment, and may skip it.
    private nonisolated static func scheduleSync() {
        let request = BGAppRefreshTaskRequest(identifier: HubSync.refreshTask)
        request.earliestBeginDate = Date(timeIntervalSinceNow: 60 * 60)
        try? BGTaskScheduler.shared.submit(request)
    }
}
