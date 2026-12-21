import SwiftUI
#if os(iOS)
import FamilyControls
#endif

public struct SettingsScreen: View {
    @Environment(AppState.self) private var state

    public init() {}

    public var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    ConnectionStatusCard()

                    HubCard()

                    if !state.calendars.isEmpty {
                        AlignmentCard {
                            VStack(alignment: .leading, spacing: 12) {
                                SectionLabel("Calendars")
                                ForEach(state.calendars) { calendar in
                                    Toggle(calendar.name, isOn: Binding(
                                        get: { calendar.isEnabled },
                                        set: { state.toggleCalendar(id: calendar.id, enabled: $0) }
                                    ))
                                    .font(.alignmentBody)
                                    .tint(AlignmentTheme.accent)
                                }
                            }
                        }
                    }

                    AlignmentCard {
                        VStack(alignment: .leading, spacing: 12) {
                            SectionLabel("About")
                            SettingsRow(icon: "info.circle", title: "Version", value: "1.0.0")
                            SettingsRow(icon: "internaldrive", title: "Data storage", value: state.isHubPaired ? "This iPhone and your Mac" : "Local only")
                        }
                    }

                    #if DEBUG
                    Button("Reseed test goals") { state.reseedTestGoals() }
                        .font(.system(size: 14, weight: .semibold))
                        .tint(AlignmentTheme.accent)
                    Button("Show onboarding") { state.restartOnboarding() }
                        .font(.system(size: 14, weight: .semibold))
                        .tint(AlignmentTheme.accent)
                    #endif

                    HStack(alignment: .top, spacing: 12) {
                        Image(systemName: "checkmark.shield.fill")
                            .foregroundStyle(AlignmentTheme.accent)
                        Text(state.isHubPaired
                            ? "Goals, calendar and Health data go to your Mac, encrypted, over your local network. Assistants you connect there can read them."
                            : "All your data stays on your device. Reviews and plans are worked out on your phone.")
                            .font(.alignmentCaption)
                            .foregroundStyle(AlignmentTheme.textPrimary)
                    }
                    .padding(.vertical, 14)
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 16)
            }
            .background(AlignmentTheme.background)
            .navigationTitle("Settings")
            .inlineNavigationTitle()
        }
    }
}

struct SettingsRow: View {
    let icon: String
    let title: String
    let value: String

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: icon)
                .font(.system(size: 15))
                .foregroundStyle(AlignmentTheme.textSecondary)
                .frame(width: 20)
            Text(title)
                .font(.alignmentBody)
                .foregroundStyle(AlignmentTheme.textPrimary)
            Spacer()
            Text(value)
                .font(.alignmentCaption)
                .foregroundStyle(AlignmentTheme.textSecondary)
        }
        .padding(.vertical, 11)
    }
}

/// Per-source connect rows. Screen Time is shown as permanently unavailable
/// rather than as a broken connect button.
struct ConnectionStatusCard: View {
    @Environment(AppState.self) private var state
    @State private var isPickingApps = false
    #if os(iOS)
    @State private var appSelection = FamilyActivitySelection()
    #endif

    /// First tap asks for Screen Time access and goes straight on to the app
    /// picker; after that the button just reopens the picker.
    private var screenTimeAction: (() -> Void)? {
        guard state.isScreenTimeAvailable else { return nil }
        return {
            Task {
                if !state.isScreenTimeAuthorized { await state.connectScreenTime() }
                guard state.isScreenTimeAuthorized else { return }
                #if os(iOS)
                appSelection = state.screenTimeSelection
                #endif
                isPickingApps = true
            }
        }
    }

    var body: some View {
        AlignmentCard {
            VStack(alignment: .leading, spacing: 12) {
                SectionLabel("Data sources")

                ConnectionRow(
                    icon: "calendar",
                    title: "Calendar",
                    subtitle: state.isCalendarConnected ? "Connected" : "Not connected",
                    isConnected: state.isCalendarConnected,
                    action: state.isCalendarConnected ? nil : { Task { await state.connectCalendar() } }
                )

                ConnectionRow(
                    icon: "heart.fill",
                    title: "Health",
                    subtitle: state.isHealthConnected ? "Uses the data you allow in Health" : "Not connected",
                    isConnected: state.isHealthConnected,
                    action: state.isHealthConnected ? nil : { Task { await state.connectHealth() } }
                )

                ConnectionRow(
                    icon: "hourglass",
                    title: "Screen Time",
                    subtitle: state.screenTimeStatus,
                    isConnected: state.isScreenTimeConnected,
                    isUnavailable: !state.isScreenTimeAvailable,
                    actionTitle: state.isScreenTimeAuthorized ? "Choose apps" : "Connect",
                    action: screenTimeAction
                )

                Button("Open system settings") { state.openSystemSettings() }
                    .font(.system(size: 13, weight: .semibold))
                    .tint(AlignmentTheme.accent)
            }
        }
        #if os(iOS)
        .familyActivityPicker(
            headerText: "Choose the apps and categories that pull you away from your goals.",
            isPresented: $isPickingApps,
            selection: $appSelection
        )
        .onChange(of: isPickingApps) { _, isOpen in
            guard !isOpen else { return }
            Task { await state.setScreenTimeSelection(appSelection) }
        }
        #endif
    }
}

public struct ConnectionRow: View {
    let icon: String
    let title: String
    let subtitle: String
    let isConnected: Bool
    var isUnavailable = false
    var actionTitle = "Connect"
    var action: (() -> Void)?

    public init(
        icon: String, title: String, subtitle: String, isConnected: Bool,
        isUnavailable: Bool = false, actionTitle: String = "Connect", action: (() -> Void)? = nil
    ) {
        self.icon = icon
        self.title = title
        self.subtitle = subtitle
        self.isConnected = isConnected
        self.isUnavailable = isUnavailable
        self.actionTitle = actionTitle
        self.action = action
    }

    /// Stable handle for UI tests — several rows share the label "Connect".
    private var identifier: String {
        title.lowercased().replacingOccurrences(of: " ", with: "-")
    }

    private var dotColor: Color {
        if isUnavailable { return AlignmentTheme.textMuted }
        return isConnected ? AlignmentTheme.good : AlignmentTheme.warn
    }

    public var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: icon)
                .font(.system(size: 15))
                .foregroundStyle(AlignmentTheme.textSecondary)
                .frame(width: 20)

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Circle().fill(dotColor).frame(width: 6, height: 6)
                    Text(title)
                        .font(.alignmentBody)
                        .foregroundStyle(AlignmentTheme.textPrimary)
                }
                Text(subtitle)
                    .font(.system(size: 11))
                    .foregroundStyle(AlignmentTheme.textMuted)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("status-\(identifier)")
            }

            Spacer(minLength: 0)

            if let action {
                Button(actionTitle, action: action)
                    .font(.system(size: 13, weight: .semibold))
                    .tint(AlignmentTheme.accent)
                    .accessibilityIdentifier("connect-\(identifier)")
            }
        }
        .padding(.vertical, 11)
    }
}
