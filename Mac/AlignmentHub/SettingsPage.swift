import AlignmentKit
import HubKit
import SwiftUI

/// Both devices side by side.
struct SettingsPage: View {
    @Environment(HubModel.self) private var model
    @State private var copied: String?
    @State private var isResetting = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                Problems()
                HStack(alignment: .top, spacing: 44) {
                    mac.frame(maxWidth: .infinity, alignment: .topLeading)
                    phone.frame(maxWidth: .infinity, alignment: .topLeading)
                }
                assistant
                footer
            }
            .frame(maxWidth: 1200)
            .padding(.horizontal, 36)
            .padding(.vertical, 18)
            .frame(maxWidth: .infinity)
        }
        .confirmationDialog("Reset the pairing key?", isPresented: $isResetting) {
            Button("Reset", role: .destructive) { model.resetPairingKey() }
        } message: {
            Text("Your iPhone stops syncing until you pair it again with the new key.")
        }
    }

    // MARK: - This Mac

    private var mac: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("This Mac").font(.alignmentHeadline).foregroundStyle(AlignmentTheme.textPrimary).padding(.bottom, 6)
            Rule()
            ConnectionRow(
                icon: "hourglass", title: "App use",
                subtitle: model.lastCollect.map { "Mac and iPhone apps, collected \(ago($0))" } ?? "Not collected yet",
                isConnected: model.hasAccess && model.collectProblem == nil && model.lastCollect != nil,
                actionTitle: model.isCollecting ? "Collecting…" : "Collect now",
                action: { Task { await model.collect() } }
            )
            .disabled(model.isCollecting)
            Rule()
            ConnectionRow(
                icon: "calendar", title: "Calendar",
                subtitle: model.canEditCalendar ? "Connected" : "Not connected",
                isConnected: model.canEditCalendar,
                action: model.canEditCalendar ? nil : { Task { await model.connectCalendar() } }
            )
            Rule()
            fitbit
            Rule()
            press
            Rule()
            toggle("Open at login", isOn: model.opensAtLogin, set: model.setOpensAtLogin).padding(.vertical, 8)
            if !model.macCalendars.isEmpty {
                calendars(model.macCalendars.map { ($0.id, $0.name, $0.isEnabled) }) { id, isEnabled in
                    Task { await model.toggleMacCalendar(id, isEnabled: isEnabled) }
                }
                EmptyNote("Missing one? Add its account in System Settings > Internet Accounts.").padding(.top, 6)
            }
        }
    }

    private var fitbit: some View {
        VStack(alignment: .leading, spacing: 2) {
            ConnectionRow(
                icon: "bed.double.fill", title: "Fitbit",
                subtitle: fitbitStatus,
                isConnected: model.isFitbitConnected && model.fitbitProblem == nil,
                actionTitle: model.isConnectingFitbit ? "Waiting for Google…" : model.isFitbitConnected ? "Reconnect" : "Connect",
                action: { Task { await model.connectFitbit() } }
            )
            .disabled(model.isConnectingFitbit)
            if let problem = model.fitbitProblem {
                Text(problem).font(.alignmentCaption).foregroundStyle(AlignmentTheme.warn)
                    .fixedSize(horizontal: false, vertical: true).padding(.leading, 32)
            }
            if model.isFitbitConnected {
                Button("Disconnect Fitbit") { model.disconnectFitbit() }
                    .buttonStyle(LinkStyle(color: AlignmentTheme.textSecondary))
                    .padding(.leading, 32).padding(.bottom, 6)
            }
        }
    }

    private var press: some View {
        VStack(alignment: .leading, spacing: 2) {
            ConnectionRow(
                icon: "newspaper.fill", title: "Private Press",
                subtitle: pressStatus,
                isConnected: model.isPressConnected && model.pressProblem == nil && model.lastPress != nil,
                actionTitle: model.isSendingPress ? "Sending…" : model.isPressConnected ? "Send now" : "Paste code",
                action: { Task { model.isPressConnected ? await model.sendPress() : await model.connectPress() } }
            )
            .disabled(model.isSendingPress)
            if let problem = model.pressProblem {
                Text(problem).font(.alignmentCaption).foregroundStyle(AlignmentTheme.warn)
                    .fixedSize(horizontal: false, vertical: true).padding(.leading, 32)
            }
            if model.isPressConnected {
                HStack(spacing: 14) {
                    Button("Paste a new code") { Task { await model.connectPress() } }
                    Button("Disconnect") { model.disconnectPress() }
                }
                .buttonStyle(LinkStyle(color: AlignmentTheme.textSecondary))
                .padding(.leading, 32).padding(.bottom, 6)
            }
        }
    }

    private var pressStatus: String {
        guard model.isPressConnected else {
            return "Sleep, screen time and goals in your morning paper. Copy the code from Private Press Settings, then paste it here"
        }
        return model.lastPress.map { "Today's summary sent \(ago($0))" } ?? "Connected, nothing sent yet"
    }

    private var fitbitStatus: String {
        if model.isConnectingFitbit { return "Sign in with Google in your browser" }
        guard model.isFitbitConnected else { return "Sleep, heart rate and active minutes, read straight from Fitbit" }
        return model.lastFitbit.map { "Sleep and heart rate, read \(ago($0))" } ?? "Connected, not read yet"
    }

    // MARK: - iPhone

    private var phone: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("iPhone").font(.alignmentHeadline).foregroundStyle(AlignmentTheme.textPrimary).padding(.bottom, 6)
            Rule()
            ConnectionRow(
                icon: "iphone", title: "Alignment on iPhone",
                subtitle: syncStatus,
                isConnected: model.lastSync != nil,
                actionTitle: copied == "key" ? "Copied" : "Copy pairing key",
                action: {
                    model.copyPairingKey()
                    copied = "key"
                }
            )
            if let phone = model.phone {
                Rule()
                ConnectionRow(
                    icon: "calendar", title: "Calendar",
                    subtitle: phone.hasCalendar ? "Connected" : "Connect it in Settings on your iPhone",
                    isConnected: phone.hasCalendar
                )
                Rule()
                ConnectionRow(
                    icon: "heart.fill", title: "Health",
                    subtitle: phone.hasHealth ? "Uses the data you allow in Health" : "Connect it in Settings on your iPhone",
                    isConnected: phone.hasHealth
                )
                if !phone.calendars.isEmpty {
                    Rule()
                    calendars(phone.calendars.map { ($0.id, $0.name, $0.isEnabled) }, set: model.togglePhoneCalendar)
                }
            } else {
                Rule()
                EmptyNote("Copy the key, then paste it in Settings on your iPhone. After that, goals and calendar choices you change here update your iPhone when it syncs.")
                    .padding(.vertical, 10)
            }
        }
    }

    private var syncStatus: String {
        if copied == "key" { return "Paste the key in Settings on your iPhone" }
        let synced = model.lastSync.map { "Synced \(ago($0))" } ?? "Not synced yet"
        guard model.waitingChanges > 0 else { return synced }
        let waiting = model.waitingChanges == 1 ? "1 change" : "\(model.waitingChanges) changes"
        return "\(synced). \(waiting) waiting. Open Alignment on your iPhone to sync."
    }

    // MARK: - Shared

    private func calendars(_ items: [(id: String, name: String, isEnabled: Bool)], set: @escaping (String, Bool) -> Void) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            SectionLabel("Calendars").padding(.top, 12).padding(.bottom, 2)
            ForEach(items, id: \.id) { item in toggle(item.name, isOn: item.isEnabled) { set(item.id, $0) } }
        }
    }

    private func toggle(_ label: String, isOn: Bool, set: @escaping (Bool) -> Void) -> some View {
        Toggle(isOn: Binding(get: { isOn }, set: set)) {
            Text(label).font(.system(size: 14, design: .serif)).foregroundStyle(AlignmentTheme.textPrimary)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .toggleStyle(.switch)
        .controlSize(.mini)
    }

    private var assistant: some View {
        AlignmentCard(padding: 16) {
            VStack(alignment: .leading, spacing: 2) {
                SectionLabel("Assistant")
                // The hub can't tell whether Claude is set up, so the dot stays grey.
                ConnectionRow(
                    icon: "text.bubble", title: "Claude Code",
                    subtitle: copied == "claude" ? "Paste the command in Terminal" : "Reads your time, sleep, calendar and app categories. Cannot change your data.",
                    isConnected: false, isUnavailable: true,
                    actionTitle: copied == "claude" ? "Copied" : "Copy setup command",
                    action: {
                        model.copyClaudeCommand()
                        copied = "claude"
                    }
                )
                if let host = model.mailboxHost {
                    Rule()
                    ConnectionRow(
                        icon: "tray.2", title: "Mailbox",
                        subtitle: model.mailboxProblem
                            ?? model.lastMailbox.map { "Encrypted messages for the iPhone, left on \(host) \(ago($0))" }
                            ?? "Leaves encrypted messages for the iPhone on \(host) after each collection",
                        isConnected: model.mailboxProblem == nil && model.lastMailbox != nil,
                        actionTitle: model.isCollecting ? "Syncing…" : "Sync now",
                        action: { Task { await model.collect() } }
                    )
                    .disabled(model.isCollecting)
                }
                if let destination = model.serverCopyDestination {
                    Rule()
                    ConnectionRow(
                        icon: "server.rack", title: "Server copy",
                        subtitle: model.serverCopyProblem
                            ?? model.lastServerCopy.map { "A read-only copy for MCP, sent to \(destination) \(ago($0))" }
                            ?? "Sends a read-only copy to \(destination) after each collection",
                        isConnected: model.serverCopyProblem == nil && model.lastServerCopy != nil,
                        actionTitle: model.isCollecting ? "Sending…" : "Send now",
                        action: { Task { await model.collect() } }
                    )
                    .disabled(model.isCollecting)
                }
            }
        }
    }

    private var footer: some View {
        VStack(alignment: .leading, spacing: 14) {
            Rule()
            HStack(spacing: 20) {
                if let since = model.historySince {
                    EmptyNote("History since \(since.formatted(.dateTime.month(.abbreviated).day().year()))")
                }
                Spacer()
                Button("Reset pairing key…") { isResetting = true }
                Button("Quit") { NSApp.terminate(nil) }
            }
            .buttonStyle(LinkStyle(color: AlignmentTheme.textSecondary))
        }
    }
}
