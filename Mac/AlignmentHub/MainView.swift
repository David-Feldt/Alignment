import AlignmentKit
import HubKit
import SwiftUI

enum Page: String, CaseIterable {
    case time = "Time", goals = "Goals", calendar = "Calendar", settings = "Settings"

    var color: Color {
        switch self {
        case .time: return Rainbow.color(0)
        case .calendar: return Rainbow.color(2)
        case .goals: return Rainbow.color(3)
        case .settings: return Rainbow.color(5)
        }
    }
}

struct MainView: View {
    @Environment(HubModel.self) private var model
    @AppStorage("page") private var page = Page.time

    var body: some View {
        @Bindable var model = model
        VStack(spacing: 0) {
            HStack(alignment: .firstTextBaseline) {
                Text("Alignment").font(.alignmentMasthead).foregroundStyle(AlignmentTheme.textPrimary)
                Spacer()
                TextTabs(options: Page.allCases.map { ($0, $0.rawValue) }, selection: $page, color: \.color)
                Button { Task { await model.collect() } } label: {
                    Image(systemName: "arrow.clockwise")
                        .opacity(model.isCollecting ? 0 : 1)
                        .overlay { if model.isCollecting { ProgressView().controlSize(.small) } }
                }
                .keyboardShortcut("r")
                .disabled(model.isCollecting)
                .help("Reload app use and calendar (⌘R). Goals and Health arrive when the iPhone syncs.")
                .accessibilityLabel(model.isCollecting ? "Reloading" : "Reload")
                .padding(.leading, 16)
            }
            .padding(.horizontal, 36)
            .padding(.bottom, 10)
            RainbowRule().padding(.horizontal, 36)

            switch page {
            case .time: TimePage()
            case .calendar: CalendarPage()
            case .goals: GoalsPage()
            case .settings: SettingsPage()
            }
        }
        .background(AlignmentTheme.background)
        .background { shortcuts }
        .buttonStyle(LinkStyle())
        .tint(AlignmentTheme.accent)
        .environment(\.colorScheme, .light)
        .onAppear { model.refresh() }
        .alert(model.message ?? "", isPresented: Binding(get: { model.message != nil }, set: { if !$0 { model.message = nil } })) {
            Button("OK") { model.message = nil }
        }
    }

    /// Command-1 to Command-4.
    private var shortcuts: some View {
        ForEach(Array(Page.allCases.enumerated()), id: \.element) { index, item in
            Button("") { page = item }.keyboardShortcut(KeyEquivalent(Character("\(index + 1)")))
        }
        .opacity(0)
        .accessibilityHidden(true)
    }
}

struct MenuPanel: View {
    @Environment(HubModel.self) private var model

    var body: some View {
        let screen = model.today?.screen
        VStack(alignment: .leading, spacing: 14) {
            RainbowRule()
            VStack(alignment: .leading, spacing: 6) {
                SectionLabel("Screen time today")
                Text(recorded(screen?.combined)).font(.alignmentFigure).foregroundStyle(AlignmentTheme.textPrimary)
                Text("Mac \(recorded(screen?.mac)) · iPhone \(recorded(screen?.iphone))")
                    .font(.alignmentByline)
                    .foregroundStyle(AlignmentTheme.textSecondary)
            }
            if let apps = screen?.apps, !apps.isEmpty {
                Rule()
                AppList(apps: Array(apps.prefix(5)))
            }
            Problems()
            Rule()
            HStack {
                Button("Open Alignment Hub") { (NSApp.delegate as? AppDelegate)?.showWindow() }
                Spacer()
                Button("Quit") { NSApp.terminate(nil) }
                    .buttonStyle(LinkStyle(color: AlignmentTheme.textSecondary))
            }
        }
        .buttonStyle(LinkStyle())
        .padding(18)
        .frame(width: 300, alignment: .leading)
        .background(AlignmentTheme.background)
        .environment(\.colorScheme, .light)
        .onAppear { model.refresh() }
    }
}
