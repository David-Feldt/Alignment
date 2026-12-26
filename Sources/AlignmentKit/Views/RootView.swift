import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

/// The four-tab shell: Review, Plan, Goals, Settings.
public struct RootView: View {
    @State private var state = AppState()
    @State private var selection: Tab = .review
    @Environment(\.scenePhase) private var scenePhase

    enum Tab: Hashable {
        case review, plan, goals, settings
    }

    public init() {
        Self.applyEditorialChrome()
    }

    /// SwiftUI has no hook for the navigation bar's font, so the serif is set
    /// through the UIKit appearance proxy — otherwise every screen title stays
    /// sans while the rest of the app is serif.
    private static func applyEditorialChrome() {
        #if canImport(UIKit) && os(iOS)
        let appearance = UINavigationBarAppearance()
        appearance.configureWithOpaqueBackground()
        appearance.backgroundColor = .white
        appearance.shadowColor = .clear

        let base = UIFont.systemFont(ofSize: 17, weight: .semibold)
        if let serif = base.fontDescriptor.withDesign(.serif) {
            appearance.titleTextAttributes = [
                .font: UIFont(descriptor: serif, size: 17),
                .foregroundColor: UIColor.black,
            ]
        }

        UINavigationBar.appearance().standardAppearance = appearance
        UINavigationBar.appearance().scrollEdgeAppearance = appearance
        UINavigationBar.appearance().compactAppearance = appearance
        #endif
    }

    public var body: some View {
        Group {
            if state.needsOnboarding {
                OnboardingView()
                    .transition(.opacity)
            } else {
                tabs
            }
        }
        .animation(.easeInOut(duration: 0.25), value: state.needsOnboarding)
        .environment(state)
        .task { await state.initialize() }
    }

    private var tabs: some View {
        TabView(selection: $selection) {
            ReviewScreen()
                .tabItem { Label("Review", systemImage: "square.text.square") }
                .tag(Tab.review)

            GoalsScreen()
                .tabItem { Label("Goals", systemImage: "flag.fill") }
                .tag(Tab.goals)

            PlanScreen()
                .tabItem { Label("Plan", systemImage: "calendar") }
                .tag(Tab.plan)

            SettingsScreen()
                .tabItem { Label("Settings", systemImage: "gearshape.fill") }
                .tag(Tab.settings)
        }
        .tint(AlignmentTheme.textPrimary)
        .onChange(of: scenePhase) { _, phase in
            guard phase == .active else {
                if phase == .inactive { Task { await state.publishWidget() } }
                return
            }
            state.refreshPlanDateIfPast()
            Task {
                await state.reloadScreenTime()
                await state.syncHub()
                await state.publishWidget()
            }
        }
        .onChange(of: selection) { _, tab in
            guard tab == .review else { return }
            Task { await state.reloadScreenTime() }
        }
    }
}
