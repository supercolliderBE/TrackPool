import SwiftUI
import AppKit

/// Visual language shared with the IndustrialDVS Mixxx skin (industrial_modern.qss):
/// near-black ground, slightly lighter panels, hairline separators, teal accent, Inter.
enum Theme {
    // Surfaces
    static let ground   = Color(hex: 0x0e0f11)   // track table
    static let panel    = Color(hex: 0x121418)   // sidebar, pool
    static let bar      = Color(hex: 0x111316)   // info bars (player, headers)
    static let deep     = Color(hex: 0x08090a)
    static let line     = Color(hex: 0x1c1f24)   // panel borders
    static let rowLine  = Color(hex: 0x16191d)   // row separators
    static let hover    = Color(hex: 0x1a1d22)
    static let scroll   = Color(hex: 0x3a3f47)

    // Text
    static let text     = Color(hex: 0xe8eaed)
    static let muted    = Color(hex: 0xa8aeb6)
    static let dim      = Color(hex: 0x8b929c)

    // Accent (teal) and selection
    static let accent       = Color(hex: 0x1f6f74)
    static let accentHover  = Color(hex: 0x2a8f95)
    static let accentBright = Color(hex: 0x2fb7bd)
    static let selectedRow  = Color(hex: 0x163d42)

    // Deck colours
    static let deckA     = Color(hex: 0x0040ff)
    static let deckAHi   = Color(hex: 0x2a6bff)
    static let deckB     = Color(hex: 0x00a830)
    static let deckBHi   = Color(hex: 0x00d040)
    static let warn      = Color(hex: 0xff8a00)

    private static let hasInter = NSFont(name: "Inter", size: 12) != nil

    /// Inter when installed (brew install --cask font-inter), otherwise the system font.
    static func font(_ size: CGFloat, _ weight: Font.Weight = .regular) -> Font {
        hasInter ? .custom("Inter", size: size).weight(weight) : .system(size: size, weight: weight)
    }

    static func mono(_ size: CGFloat, _ weight: Font.Weight = .regular) -> Font {
        hasInter ? .custom("Inter", size: size).weight(weight).monospacedDigit() : .system(size: size, weight: weight).monospacedDigit()
    }
}

extension Color {
    init(hex: UInt32) {
        self.init(.sRGB,
                  red: Double((hex >> 16) & 0xff) / 255,
                  green: Double((hex >> 8) & 0xff) / 255,
                  blue: Double(hex & 0xff) / 255,
                  opacity: 1)
    }
}

/// Solid, flat button like the skin's load/view buttons.
struct SolidButtonStyle: ButtonStyle {
    var color: Color = Theme.accent
    var hoverColor: Color = Theme.accentHover
    var pressedColor: Color = Theme.accentBright
    var height: CGFloat = 36
    var fontSize: CGFloat = 14
    @Environment(\.isEnabled) private var isEnabled
    @State private var hovering = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(Theme.font(fontSize, .bold))
            .foregroundStyle(.white)
            .padding(.horizontal, 12)
            .frame(maxWidth: .infinity, minHeight: height)
            .background(RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(configuration.isPressed ? pressedColor : (hovering ? hoverColor : color)))
            .opacity(isEnabled ? 1 : 0.4)
            .contentShape(Rectangle())
            .onHover { hovering = $0 }
    }
}

/// Small flat button (secondary actions).
struct GhostButtonStyle: ButtonStyle {
    var active = false
    @State private var hovering = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(Theme.font(12, .semibold))
            .foregroundStyle(active ? .white : Theme.muted)
            .padding(.horizontal, 10).padding(.vertical, 5)
            .background(RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(active ? Theme.accent : (configuration.isPressed ? Theme.line : (hovering ? Theme.hover : .clear))))
            .contentShape(Rectangle())
            .onHover { hovering = $0 }
    }
}

/// Icon-only button in the dim palette, brightening on hover.
struct IconButtonStyle: ButtonStyle {
    var tint: Color = Theme.dim
    @State private var hovering = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundStyle(hovering || configuration.isPressed ? Theme.text : tint)
            .contentShape(Rectangle())
            .onHover { hovering = $0 }
    }
}

/// Thin scrubbable progress line (used by the player bar).
struct ProgressLine: View {
    let value: Double          // 0...1
    var color: Color = Theme.deckAHi
    var height: CGFloat = 3
    var onSeek: ((Double) -> Void)?

    var body: some View {
        GeometryReader { g in
            ZStack(alignment: .leading) {
                Rectangle().fill(Theme.line)
                Rectangle().fill(color).frame(width: max(0, min(1, value)) * g.size.width)
            }
            .frame(height: height)
            .frame(maxHeight: .infinity)
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).onChanged { v in
                onSeek?(max(0, min(1, v.location.x / max(1, g.size.width))))
            })
        }
        .frame(height: max(height, 10))
    }
}
