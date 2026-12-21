import AlignmentKit
import HubKit
import SwiftUI

func duration(_ minutes: Double) -> String {
    let minutes = Int(minutes.rounded())
    guard minutes >= 60 else { return "\(minutes)m" }
    return minutes % 60 == 0 ? "\(minutes / 60)h" : "\(minutes / 60)h \(minutes % 60)m"
}

/// Empty readings display as zero, matching the daily trend lines.
func recorded(_ minutes: Double?) -> String {
    duration(max(0, minutes ?? 0))
}

func ago(_ date: Date) -> String { date.formatted(.relative(presentation: .named)) }

/// A stable purpose palette for app activity, shared across devices.
/// Defaults are suggestions; the app list lets the user correct any assignment.
extension ActivityPurpose {
    func color(on device: Device) -> Color { color(onMac: device == .mac) }
}

/// The goal categories' hues, red through violet.
enum Rainbow {
    static let colors = GoalCategory.all.filter { $0.key != "other" }.map(\.color)

    static func color(_ index: Int) -> Color { colors[index % colors.count] }

    /// Full strength for the eight most used, then a lighter round, then grey,
    /// so a colour never stands for two apps.
    static func app(rank: Int) -> Color {
        switch rank {
        case ..<colors.count: return colors[rank]
        case ..<(colors.count * 2): return colors[rank - colors.count].opacity(0.45)
        default: return Color(hex: 0xB8B8B8)
        }
    }
}

struct RainbowRule: View {
    var body: some View {
        HStack(spacing: 0) {
            ForEach(Rainbow.colors.indices, id: \.self) { Rectangle().fill(Rainbow.colors[$0]) }
        }
        .frame(height: 4)
        .accessibilityHidden(true)
    }
}

extension DayTime.Kind {
    var color: Color {
        switch self {
        case .sleep: return AlignmentTheme.Activity.sleep
        case .calendar: return AlignmentTheme.Activity.calendar
        case .iphone: return AlignmentTheme.Activity.phone
        case .mac: return AlignmentTheme.Activity.mac
        case .free: return Color(hex: 0xEDEDED)
        }
    }
}

/// The app's blue text button. macOS would otherwise draw a grey bezel.
struct LinkStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled
    var color = AlignmentTheme.accent

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 13, weight: .semibold))
            .foregroundStyle(isEnabled ? color : AlignmentTheme.textMuted)
            .opacity(configuration.isPressed ? 0.6 : 1)
            .contentShape(Rectangle())
    }
}

/// Tracked capitals with a rule under the chosen one.
struct TextTabs<Value: Hashable>: View {
    let options: [(value: Value, label: String)]
    @Binding var selection: Value
    var color: (Value) -> Color = { _ in AlignmentTheme.ruleStrong }

    var body: some View {
        HStack(spacing: 22) {
            ForEach(options, id: \.value) { option in
                let isSelected = option.value == selection
                Button { selection = option.value } label: {
                    Text(option.label.uppercased())
                        .font(.alignmentLabel)
                        .tracking(1.2)
                        .foregroundStyle(isSelected ? AlignmentTheme.textPrimary : AlignmentTheme.textMuted)
                        .padding(.vertical, 6)
                        .overlay(alignment: .bottom) {
                            if isSelected { Rule(color: color(option.value), height: 3) }
                        }
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(isSelected ? .isSelected : [])
            }
        }
    }
}

/// Back, a label, forward: the phone's day navigator.
struct PageStepper: View {
    let label: String
    var isAway = false
    var canGoBack = true
    var canGoForward = true
    let move: (Int) -> Void

    var body: some View {
        HStack(spacing: 6) {
            arrow("chevron.left", "Back", -1, canGoBack)
            Text(label.uppercased())
                .font(.alignmentLabel)
                .tracking(1.2)
                .foregroundStyle(isAway ? AlignmentTheme.accent : AlignmentTheme.textPrimary)
                .frame(minWidth: 170)
            arrow("chevron.right", "Forward", 1, canGoForward)
        }
    }

    private func arrow(_ icon: String, _ name: String, _ step: Int, _ isOn: Bool) -> some View {
        Button { move(step) } label: {
            Image(systemName: icon)
                .foregroundStyle(isOn ? AlignmentTheme.textSecondary : AlignmentTheme.border)
                .padding(8)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!isOn)
        .accessibilityLabel(name)
    }
}

/// A plain serif text field on a hairline.
struct LineField: View {
    let prompt: String
    @Binding var text: String
    var lines: ClosedRange<Int> = 1...1

    var body: some View {
        VStack(spacing: 6) {
            TextField(prompt, text: $text, axis: lines.upperBound > 1 ? .vertical : .horizontal)
                .textFieldStyle(.plain)
                .lineLimit(lines)
                .font(.alignmentBody)
                .foregroundStyle(AlignmentTheme.textPrimary)
            Rule()
        }
    }
}

/// A small label over a control.
struct Field<Content: View>: View {
    let label: String
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(label).font(.system(size: 11)).foregroundStyle(AlignmentTheme.textMuted)
            content
        }
    }
}

struct EmptyNote: View {
    let text: String
    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text)
            .font(.alignmentCaption)
            .foregroundStyle(AlignmentTheme.textMuted)
            .fixedSize(horizontal: false, vertical: true)
    }
}

/// Something to switch on before the page can do its job.
struct Notice: View {
    let title: String
    let text: String
    let action: String
    let perform: () -> Void

    var body: some View {
        // One line across a page, stacked in a narrow column.
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 24) {
                words.frame(minWidth: 400, alignment: .leading)
                Spacer(minLength: 0)
                button
            }
            VStack(alignment: .leading, spacing: 12) {
                words
                button
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(AlignmentTheme.surfaceLight)
    }

    private var words: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.alignmentTitle).foregroundStyle(AlignmentTheme.textPrimary)
            Text(text)
                .font(.alignmentCaption)
                .foregroundStyle(AlignmentTheme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var button: some View { Button(action, action: perform).buttonStyle(EditorialButtonStyle()).fixedSize() }
}

struct Problems: View {
    @Environment(HubModel.self) private var model

    var body: some View {
        if !model.hasAccess {
            Notice(
                title: "Turn on Full Disk Access",
                text: "Alignment Hub can't read new app use without it. Turn it on, then quit and reopen the app.",
                action: "Open Privacy settings"
            ) { model.openPrivacySettings() }
        }
        ForEach([model.collectProblem, model.syncProblem].compactMap { $0 }, id: \.self) { problem in
            Text(problem)
                .font(.alignmentCaption)
                .foregroundStyle(AlignmentTheme.warn)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

struct AppList: View {
    @Environment(HubModel.self) private var model
    let apps: [Report.AppTotal]

    var body: some View {
        VStack(spacing: 9) {
            ForEach(apps) { app in
                HStack(spacing: 8) {
                    Rectangle().fill(model.color(app.app, on: app.device)).frame(width: 10, height: 10)
                        .accessibilityHidden(true)
                    Text(displayName(app.app))
                        .font(.system(size: 14, design: .serif))
                        .foregroundStyle(AlignmentTheme.textPrimary)
                        .lineLimit(1)
                    Image(systemName: app.device == .mac ? "laptopcomputer" : "iphone")
                        .font(.system(size: 10))
                        .foregroundStyle(AlignmentTheme.textMuted)
                        .accessibilityLabel(app.device.label)
                    Spacer(minLength: 8)
                    Text(duration(app.minutes))
                        .font(.system(size: 12, weight: .semibold))
                        .monospacedDigit()
                        .foregroundStyle(AlignmentTheme.textSecondary)
                }
                .help("\(app.app) on \(app.device.label) · \(model.purpose(app.app).rawValue). Right-click to change type.")
                .contextMenu {
                    ForEach(ActivityPurpose.allCases) { purpose in
                        Button {
                            model.setPurpose(purpose, for: app.app)
                        } label: {
                            Label(purpose.rawValue, systemImage: model.purpose(app.app) == purpose ? "checkmark.circle.fill" : "circle")
                        }
                    }
                    Divider()
                    Button("Use suggested type") { model.setPurpose(nil, for: app.app) }
                }
            }
        }
    }
}

/// What Claude suggested, answered here or on the phone.
struct Suggestions: View {
    @Environment(HubModel.self) private var model
    @State private var answering: String?

    var body: some View {
        if !model.proposals.isEmpty {
            AlignmentCard(padding: 16) {
                VStack(alignment: .leading, spacing: 16) {
                    SectionLabel("Suggested by your assistant")
                    ForEach(model.proposals) { proposal in row(proposal) }
                }
            }
        }
    }

    private func row(_ proposal: HubProposal) -> some View {
        let goal = model.goals.first { $0.id == proposal.goal?.goalId }
        return VStack(alignment: .leading, spacing: 4) {
            Text(proposal.title(for: goal)).font(.alignmentBody).foregroundStyle(AlignmentTheme.textPrimary)
            Text(proposal.detail(for: goal)).font(.alignmentByline).foregroundStyle(AlignmentTheme.textSecondary)
            if let reason = proposal.reason {
                Text(reason).font(.alignmentByline).foregroundStyle(AlignmentTheme.textMuted)
            }
            HStack(spacing: 18) {
                Button(proposal.block == nil ? "Accept" : "Add to calendar") {
                    answering = proposal.id
                    Task {
                        await model.accept(proposal)
                        answering = nil
                    }
                }
                .disabled(proposal.block != nil && !model.canEditCalendar)
                Button("Decline") { model.decline(proposal) }
                    .buttonStyle(LinkStyle(color: AlignmentTheme.textSecondary))
            }
            .padding(.top, 4)
            .disabled(answering != nil)
        }
        .fixedSize(horizontal: false, vertical: true)
    }
}
