import SwiftUI
import UIKit

/// Rizzio's look: warm paper background, ink text, one terracotta accent, serif headings.
/// Deliberately no gradients, sparkles or emoji, so it reads like a personal tool, not an AI demo.
enum Theme {
    static let accent = Color(light: 0xB8432F, dark: 0xE07A62)       // terracotta
    static let onAccent = Color(light: 0xFFFFFF, dark: 0x1E1B18)     // text on terracotta: white is too faint on the dark mode shade
    static let background = Color(light: 0xF5F1EA, dark: 0x151413)   // warm paper
    static let card = Color(light: 0xFFFDF9, dark: 0x201E1C)
    static let ink = Color(light: 0x1E1B18, dark: 0xF2EEE8)
    static let muted = Color(light: 0x6B625A, dark: 0x9C948C)
    static let hairline = Color(light: 0xE4DDD2, dark: 0x34302C)
    static let bubbleMine = Color(light: 0x2B2622, dark: 0xF2EEE8)    // "your" message bubble
    static let bubbleMineText = Color(light: 0xFFFDF9, dark: 0x1E1B18)
    /// Softer ink for secondary text that still needs to read well.
    static let inkSoft = Color(light: 0x4A433D, dark: 0xC9C1B8)
    /// Chips, progress tracks and the keyboard's background: a shade deeper than the paper.
    static let paperDeep = Color(light: 0xEFE9E0, dark: 0x2A2724)
    /// Lines between rows inside a card.
    static let divider = Color(light: 0xEEE8DF, dark: 0x2C2926)
    static let good = Color(light: 0x2F7A45, dark: 0x6CC48A)
    static let goodSoft = Color(light: 0xDDEFE2, dark: 0x1E3325)
    static let blue = Color(light: 0x1F4E79, dark: 0x8DB8E3)
    static let blueSoft = Color(light: 0xDDE8F3, dark: 0x1B2A38)
    static let accentSoft = Color(light: 0xF7E1DA, dark: 0x3A2420)

    static func serif(_ style: UIFont.TextStyle, weight: UIFont.Weight = .semibold) -> Font {
        let base = UIFont.preferredFont(forTextStyle: style)
        let descriptor = base.fontDescriptor.withDesign(.serif)?
            .addingAttributes([.traits: [UIFontDescriptor.TraitKey.weight: weight]]) ?? base.fontDescriptor
        return Font(UIFont(descriptor: descriptor, size: 0) as CTFont)
    }

    /// Serif large titles ("Chats", "You"), like the headings in the rest of the app. Only the font changes,
    /// so the standard iOS bar behaviour (large titles collapsing as you scroll) stays.
    static func applySerifTitles() {
        let system = UIFont.systemFont(ofSize: 34, weight: .semibold)
        let serif = system.fontDescriptor.withDesign(.serif).map { UIFont(descriptor: $0, size: 34) } ?? system
        UINavigationBar.appearance().largeTitleTextAttributes = [.font: serif]
    }

    /// Serif navigation titles and the warm background everywhere, set once at launch.
    static func applyAppearance() {
        func serifUIFont(_ size: CGFloat, _ weight: UIFont.Weight) -> UIFont {
            let system = UIFont.systemFont(ofSize: size, weight: weight)
            guard let d = system.fontDescriptor.withDesign(.serif) else { return system }
            return UIFont(descriptor: d, size: size)
        }
        let nav = UINavigationBarAppearance()
        nav.configureWithTransparentBackground()
        nav.backgroundColor = UIColor(Theme.background)
        nav.largeTitleTextAttributes = [.foregroundColor: UIColor(Theme.ink)]
        nav.titleTextAttributes = [.font: serifUIFont(17, .semibold), .foregroundColor: UIColor(Theme.ink)]
        UINavigationBar.appearance().standardAppearance = nav
        UINavigationBar.appearance().scrollEdgeAppearance = nav
        UINavigationBar.appearance().compactAppearance = nav
    }
}

extension Color {
    init(light: UInt32, dark: UInt32) {
        self.init(UIColor { traits in
            let hex = traits.userInterfaceStyle == .dark ? dark : light
            return UIColor(red: CGFloat((hex >> 16) & 0xFF) / 255,
                           green: CGFloat((hex >> 8) & 0xFF) / 255,
                           blue: CGFloat(hex & 0xFF) / 255,
                           alpha: 1)
        })
    }
}

extension View {
    /// Warm paper background behind a Form/List instead of the stock grey.
    func themedList() -> some View {
        self
            .scrollContentBackground(.hidden)
            .background(Theme.background.ignoresSafeArea())
    }

    /// Rows sit on warm white cards.
    func themedRow() -> some View {
        listRowBackground(Theme.card)
    }
}

/// A button that answers the finger: it shrinks a little while pressed, or only dims with Reduce Motion on.
struct PressableStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { Pressed(configuration: configuration) }

    /// A view of its own, so it can read the settings around it.
    private struct Pressed: View {
        let configuration: Configuration
        @Environment(\.accessibilityReduceMotion) private var reduceMotion
        @Environment(\.isEnabled) private var isEnabled

        var body: some View {
            configuration.label
                .scaleEffect(configuration.isPressed && !reduceMotion ? 0.96 : 1)
                .opacity(!isEnabled ? 0.45 : configuration.isPressed ? 0.8 : 1)
                .animation(.spring(response: 0.25, dampingFraction: 1), value: configuration.isPressed)
        }
    }
}

extension ButtonStyle where Self == PressableStyle {
    static var pressable: PressableStyle { PressableStyle() }
}

/// The taps you feel, kept for moments that matter. In the keyboard, iOS plays them only with Full Access on.
enum Haptics {
    /// A reply copied or saved.
    static func success() { Task { @MainActor in UINotificationFeedbackGenerator().notificationOccurred(.success) } }
    /// A reply put in the text box, or a key pressed.
    static func tap() { Task { @MainActor in UIImpactFeedbackGenerator(style: .light).impactOccurred() } }
    /// A choice changed.
    static func selection() { Task { @MainActor in UISelectionFeedbackGenerator().selectionChanged() } }
}

/// Small uppercase label used above cards.
struct Eyebrow: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View {
        Text(text.uppercased())
            .font(.caption2.weight(.semibold))
            .tracking(1.2)
            .foregroundStyle(Theme.muted)
    }
}

// MARK: - Building blocks shared by the screens

extension View {
    /// A warm white card with a hairline border, the main surface of every screen.
    func card(padding: CGFloat = 16, radius: CGFloat = 20) -> some View {
        self
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.card)
            .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: radius, style: .continuous).stroke(Theme.hairline, lineWidth: 1))
    }
}

/// Small grey caps label above a group ("TODAY", "WHO WRITES YOUR REPLIES").
struct SectionLabel: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View {
        Text(text.uppercased())
            .font(.caption.weight(.semibold))
            .tracking(0.5)
            .foregroundStyle(Theme.muted)
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityAddTraits(.isHeader)
    }
}

/// A rounded chip: filled terracotta when selected, warm white with a border when not.
struct ChipLabel: View {
    let text: String
    var selected = false
    var dark = false // the "All" filter style: ink fill instead of terracotta
    var height: CGFloat = 36

    var body: some View {
        Text(text)
            .font(.subheadline.weight(.semibold))
            .lineLimit(1)
            .padding(.horizontal, 14)
            .frame(minHeight: height)
            .foregroundStyle(selected ? (dark ? Theme.card : Theme.onAccent) : Theme.ink)
            .background(selected ? (dark ? Theme.ink : Theme.accent) : Theme.card)
            .clipShape(Capsule())
            .overlay(Capsule().stroke(selected ? Color.clear : Theme.hairline, lineWidth: 1))
            .contentShape(Capsule())
    }
}

/// A message bubble in "your" colours, right-aligned like the messages you send.
struct MineBubble: View {
    let text: String
    var body: some View {
        Text(text)
            .font(.subheadline)
            .foregroundStyle(Theme.bubbleMineText)
            .multilineTextAlignment(.leading)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 13).padding(.vertical, 9)
            .background(Theme.bubbleMine)
            .clipShape(UnevenBubble())
    }
}

/// Rounded on every corner except the bottom right, like a sent message.
struct UnevenBubble: Shape {
    func path(in rect: CGRect) -> Path {
        let r: CGFloat = 18, small: CGFloat = 4
        var p = Path()
        p.move(to: CGPoint(x: rect.minX + r, y: rect.minY))
        p.addLine(to: CGPoint(x: rect.maxX - r, y: rect.minY))
        p.addArc(center: CGPoint(x: rect.maxX - r, y: rect.minY + r), radius: r, startAngle: .degrees(-90), endAngle: .degrees(0), clockwise: false)
        p.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY - small))
        p.addArc(center: CGPoint(x: rect.maxX - small, y: rect.maxY - small), radius: small, startAngle: .degrees(0), endAngle: .degrees(90), clockwise: false)
        p.addLine(to: CGPoint(x: rect.minX + r, y: rect.maxY))
        p.addArc(center: CGPoint(x: rect.minX + r, y: rect.maxY - r), radius: r, startAngle: .degrees(90), endAngle: .degrees(180), clockwise: false)
        p.addLine(to: CGPoint(x: rect.minX, y: rect.minY + r))
        p.addArc(center: CGPoint(x: rect.minX + r, y: rect.minY + r), radius: r, startAngle: .degrees(180), endAngle: .degrees(270), clockwise: false)
        p.closeSubpath()
        return p
    }
}

/// A coloured dot for status rows (green working, terracotta ring when something needs doing).
struct StatusDot: View {
    let ok: Bool
    var body: some View {
        Group {
            if ok {
                Circle().fill(Theme.good)
            } else {
                Circle().strokeBorder(Theme.accent, lineWidth: 2)
            }
        }
        .frame(width: 8, height: 8)
        .accessibilityHidden(true)
    }
}

/// A short confirmation that slides up from the bottom ("Copied. Paste it in Hinge.").
struct Toast: View {
    let text: String
    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "checkmark.circle.fill").foregroundStyle(Theme.good)
            Text(text).font(.subheadline.weight(.medium))
            Spacer(minLength: 0)
        }
        .foregroundStyle(Theme.background)
        .padding(.horizontal, 16).padding(.vertical, 12)
        .background(Theme.ink)
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .shadow(color: .black.opacity(0.15), radius: 10, y: 4)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.updatesFrequently)
    }
}

/// A row inside a card: title, optional value, chevron. Used for the settings-style lists.
struct CardRow<Trailing: View>: View {
    let title: String
    var subtitle: String? = nil
    @ViewBuilder var trailing: () -> Trailing

    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.body.weight(.medium)).foregroundStyle(Theme.ink)
                if let subtitle {
                    Text(subtitle).font(.caption).foregroundStyle(Theme.muted).lineLimit(2)
                }
            }
            Spacer(minLength: 8)
            trailing()
            Image(systemName: "chevron.right")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(Theme.muted)
                .accessibilityHidden(true)
        }
        .padding(.horizontal, 16)
        .frame(minHeight: 52)
        .contentShape(Rectangle())
    }
}

/// Hairline between rows inside a card.
struct RowDivider: View {
    var inset: CGFloat = 16
    var body: some View {
        Rectangle().fill(Theme.divider).frame(height: 1).padding(.leading, inset)
    }
}
