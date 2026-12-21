import SwiftUI

/// An editorial theme in the New York Times idiom: near-black on white, serif
/// for anything you read, a small tracked sans for labels, and hairline rules
/// instead of cards. NYT's own faces (Cheltenham, Imperial, Franklin) are
/// proprietary, so headlines use Apple's New York serif, which is the closest
/// thing shipped with the OS.
public enum AlignmentTheme {
    public static let background = Color.white
    public static let surface = Color.white
    /// The faint fill behind an inset row — used sparingly.
    public static let surfaceLight = Color(hex: 0xF7F7F7)
    /// Hairline rule.
    public static let border = Color(hex: 0xDFDFDF)
    /// The heavier rule that opens a section.
    public static let ruleStrong = Color(hex: 0x121212)

    public static let accent = Color(hex: 0x326891)
    public static let accentLight = Color(hex: 0x5A87A8)
    public static let good = Color(hex: 0x1A7F4B)
    public static let bad = Color(hex: 0xB03A2E)
    public static let warn = Color(hex: 0xB07D18)
    public static let info = Color(hex: 0x326891)
    public static let teal = Color(hex: 0x4A7C59)

    public static let textPrimary = Color(hex: 0x121212)
    public static let textSecondary = Color(hex: 0x5A5A5A)
    public static let textMuted = Color(hex: 0x8B8B8B)

    /// Shared with the Hub's daily metrics and trend lines.
    public enum Activity {
        public static let sleep = GoalCategory.named("learning").color
        public static let calendar = GoalCategory.named("relax").color
        public static let phone = GoalCategory.named("social").color
        public static let mac = GoalCategory.named("creative").color
        public static let free = AlignmentTheme.textSecondary
    }

    public static let cardCornerRadius: CGFloat = 0
    public static let tileCornerRadius: CGFloat = 0
}

public extension Color {
    init(hex: UInt32) {
        self.init(
            .sRGB,
            red: Double((hex >> 16) & 0xFF) / 255,
            green: Double((hex >> 8) & 0xFF) / 255,
            blue: Double(hex & 0xFF) / 255,
            opacity: 1
        )
    }
}

public extension Font {
    /// Headlines and figures are serif; anything functional stays sans.
    static let alignmentMasthead = Font.system(size: 30, weight: .bold, design: .serif)
    static let alignmentDisplay = Font.system(size: 26, weight: .bold, design: .serif)
    static let alignmentHeadline = Font.system(size: 22, weight: .semibold, design: .serif)
    static let alignmentTitle = Font.system(size: 18, weight: .semibold, design: .serif)
    static let alignmentBody = Font.system(size: 16, weight: .regular, design: .serif)
    static let alignmentFigure = Font.system(size: 28, weight: .bold, design: .serif)
    static let alignmentCaption = Font.system(size: 13, weight: .regular)
    static let alignmentLabel = Font.system(size: 11, weight: .semibold)
    static let alignmentByline = Font.system(size: 12, weight: .regular)
}

/// A hairline rule. The unit of separation in this theme — there are no cards.
public struct Rule: View {
    private let color: Color
    private let height: CGFloat

    public init(color: Color = AlignmentTheme.border, height: CGFloat = 0.5) {
        self.color = color
        self.height = height
    }

    public var body: some View {
        Rectangle()
            .fill(color)
            .frame(height: height)
    }
}

/// A section of the page. Keeps the old name so every call site still reads the
/// same, but it now renders as a ruled column rather than a floating card.
public struct AlignmentCard<Content: View>: View {
    private let padding: CGFloat
    private let content: Content

    public init(padding: CGFloat = 20, @ViewBuilder content: () -> Content) {
        self.padding = padding
        self.content = content()
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Rule()
            content
                .padding(.top, padding * 0.7)
                .padding(.bottom, padding * 0.5)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(AlignmentTheme.surface)
    }
}

/// The all-caps kicker above a section — small, tracked, sans.
public struct SectionLabel: View {
    private let text: String

    public init(_ text: String) { self.text = text }

    public var body: some View {
        Text(text.uppercased())
            .font(.alignmentLabel)
            .tracking(1.2)
            .foregroundStyle(AlignmentTheme.textPrimary)
    }
}

/// The paper's nameplate.
public struct Masthead: View {
    private let title: String
    private let subtitle: String?

    public init(_ title: String, subtitle: String? = nil) {
        self.title = title
        self.subtitle = subtitle
    }

    public var body: some View {
        VStack(spacing: 6) {
            Rule(color: AlignmentTheme.ruleStrong, height: 1)
            Text(title)
                .font(.alignmentMasthead)
                .foregroundStyle(AlignmentTheme.textPrimary)
                .padding(.vertical, 2)
            if let subtitle {
                Text(subtitle.uppercased())
                    .font(.alignmentLabel)
                    .tracking(1.4)
                    .foregroundStyle(AlignmentTheme.textSecondary)
            }
            Rule(color: AlignmentTheme.ruleStrong, height: 1)
        }
        .frame(maxWidth: .infinity)
    }
}


/// Square, tracked, sans — a press button in a paper, not a pill.
public struct EditorialButtonStyle: ButtonStyle {
    public enum Emphasis { case filled, outlined }

    private let emphasis: Emphasis

    public init(_ emphasis: Emphasis = .filled) { self.emphasis = emphasis }

    public func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.alignmentLabel)
            .tracking(1.2)
            .textCase(.uppercase)
            .foregroundStyle(emphasis == .filled ? Color.white : AlignmentTheme.textPrimary)
            .padding(.horizontal, 20)
            .padding(.vertical, 12)
            .background(emphasis == .filled ? AlignmentTheme.ruleStrong : Color.clear)
            .overlay(
                Rectangle().stroke(
                    emphasis == .filled ? Color.clear : AlignmentTheme.ruleStrong,
                    lineWidth: 1
                )
            )
            .opacity(configuration.isPressed ? 0.65 : 1)
    }
}

/// A small caps link, the way a paper points at another section.
public struct SectionLink: View {
    private let title: String

    public init(_ title: String) { self.title = title }

    public var body: some View {
        HStack(spacing: 3) {
            Text(title.uppercased())
                .font(.alignmentLabel)
                .tracking(1.2)
            Image(systemName: "chevron.right")
                .font(.system(size: 8, weight: .semibold))
        }
        .foregroundStyle(AlignmentTheme.accent)
    }
}
