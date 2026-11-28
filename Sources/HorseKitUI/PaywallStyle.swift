import SwiftUI
import HorseKitCore

// MARK: - Colours, gradients and type, from a design's theme

extension Color {
    /// `#RRGGBB` or `#RRGGBBAA`; nil for anything else.
    init?(paywallHex s: String) {
        guard s.hasPrefix("#"), s.count == 7 || s.count == 9, let v = UInt64(s.dropFirst(), radix: 16) else { return nil }
        let hasAlpha = s.count == 9
        let r = Double((v >> (hasAlpha ? 24 : 16)) & 0xFF) / 255
        let g = Double((v >> (hasAlpha ? 16 : 8)) & 0xFF) / 255
        let b = Double((v >> (hasAlpha ? 8 : 0)) & 0xFF) / 255
        let a = hasAlpha ? Double(v & 0xFF) / 255 : 1
        self.init(.sRGB, red: r, green: g, blue: b, opacity: a)
    }
}

/// A design's look: its palette resolved, its type, its corners.
struct PaywallTheme: Equatable {
    let theme: PaywallDesign.Theme
    /// Theme colours the app replaced by name (`paywallColors`), e.g. its own palette.
    var overrides: [String: Color] = [:]

    static func == (a: PaywallTheme, b: PaywallTheme) -> Bool { a.overrides == b.overrides }

    /// A hex value or a theme colour's name (which may name another, "selected" → "accent").
    func color(_ value: PaywallColor?, _ fallback: PaywallColor) -> Color {
        resolve(value ?? fallback, depth: 0) ?? resolve(fallback, depth: 0) ?? .primary
    }
    private func resolve(_ value: PaywallColor, depth: Int) -> Color? {
        if let c = Color(paywallHex: value) { return c }
        // "tint@0.6": a theme colour at an opacity.
        if let at = value.firstIndex(of: "@") {
            guard let opacity = Double(value[value.index(after: at)...]), let c = resolve(String(value[..<at]), depth: depth) else { return nil }
            return c.opacity(min(max(opacity, 0), 1))
        }
        // The app's colour for a name wins over the design's; a name the design points at another
        // name ("selected": "accent") then lands on the app's colour for that one.
        if let c = overrides[value] { return c }
        guard depth < 4, let named = theme.colors[value] else { return nil }
        return resolve(named, depth: depth + 1)
    }

    var background: Color { color("background", "#FFFFFF") }
    var text: Color { color("text", "#111111") }
    var secondaryText: Color { color("secondaryText", "#6B6B70") }
    var accent: Color { color("accent", "#5B5BF6") }
    var cornerRadius: CGFloat { CGFloat(theme.cornerRadius) }
    var colorScheme: ColorScheme { theme.appearance == .dark ? .dark : .light }

    func gradient(_ g: PaywallDesign.Gradient) -> LinearGradient {
        // CSS's angle (the dashboard previews with CSS): 0° points up, 90° right, 180° down.
        let a = g.angle * .pi / 180
        let dx = sin(a) / 2, dy = -cos(a) / 2
        return LinearGradient(colors: g.colors.map { color($0, "#000000") }, startPoint: UnitPoint(x: 0.5 - dx, y: 0.5 - dy), endPoint: UnitPoint(x: 0.5 + dx, y: 0.5 + dy))
    }

    @ViewBuilder func fill(_ f: PaywallDesign.Fill?, _ fallback: PaywallColor) -> some View {
        if let g = f?.gradient, g.colors.count >= 2 { gradient(g) } else { color(f?.color, fallback) }
    }

    // MARK: Type

    /// `design`: a block's own font design, which wins over the theme's (even its custom font).
    func font(_ style: PaywallBlock.TextStyle, weight: PaywallBlock.Weight? = nil, design own: PaywallDesign.Theme.FontDesign? = nil) -> Font {
        let base: Font
        if let own {
            base = .system(Self.textStyle(style), design: Self.design(own))
        } else if let family = theme.fontFamily, !family.isEmpty {
            base = .custom(family, size: Self.size(style), relativeTo: Self.textStyle(style))
        } else {
            base = .system(Self.textStyle(style), design: Self.design(theme.fontDesign))
        }
        return base.weight(Self.weight(weight ?? (style == .headline ? .semibold : nil)))
    }

    /// `style`, or the design's own size and weight in its place (the button "in 18 pt bold").
    /// A bundled font grows with Dynamic Type from that size through `style`; the system font by
    /// `scale`, the view's `@ScaledMetric` of 1 relative to it.
    func font(_ spec: PaywallBlock.FontSpec?, _ style: PaywallBlock.TextStyle, scale: CGFloat = 1) -> Font {
        guard let size = spec?.size.map({ CGFloat($0) }) else { return font(style, weight: spec?.weight) }
        let weight = Self.weight(spec?.weight ?? (style == .headline ? .semibold : nil))
        if let family = theme.fontFamily, !family.isEmpty {
            return Font.custom(family, size: size, relativeTo: Self.textStyle(style)).weight(weight)
        }
        return Font.system(size: size * scale, weight: weight, design: Self.design(theme.fontDesign))
    }

    static func design(_ d: PaywallDesign.Theme.FontDesign) -> Font.Design {
        switch d {
        case .default: return .default
        case .rounded: return .rounded
        case .serif: return .serif
        case .monospaced: return .monospaced
        }
    }

    static func textStyle(_ s: PaywallBlock.TextStyle) -> Font.TextStyle {
        switch s {
        case .largeTitle: return .largeTitle
        case .title: return .title
        case .title2: return .title2
        case .title3: return .title3
        case .headline: return .headline
        case .body: return .body
        case .callout: return .callout
        case .subheadline: return .subheadline
        case .footnote: return .footnote
        case .caption: return .caption
        }
    }

    /// iOS's default sizes, so a custom font scales with Dynamic Type from the same place.
    static func size(_ s: PaywallBlock.TextStyle) -> CGFloat {
        switch s {
        case .largeTitle: return 34
        case .title: return 28
        case .title2: return 22
        case .title3: return 20
        case .headline, .body: return 17
        case .callout: return 16
        case .subheadline: return 15
        case .footnote: return 13
        case .caption: return 12
        }
    }

    static func weight(_ w: PaywallBlock.Weight?) -> Font.Weight {
        switch w {
        case .medium: return .medium
        case .semibold: return .semibold
        case .bold: return .bold
        case .heavy: return .heavy
        case .black: return .black
        case .regular, nil: return .regular
        }
    }

    static func alignment(_ a: PaywallBlock.Alignment) -> (HorizontalAlignment, TextAlignment, Alignment) {
        switch a {
        case .leading: return (.leading, .leading, .leading)
        case .center: return (.center, .center, .center)
        case .trailing: return (.trailing, .trailing, .trailing)
        }
    }
}

/// An icon as a design names it: an SF Symbol ("sparkles"), an emoji or other text ("✨"), or an
/// image URL.
struct PaywallIcon: View {
    let icon: String
    let color: Color
    var size: CGFloat = 20

    var body: some View {
        if let url = URL(string: icon), icon.hasPrefix("http") || icon.hasPrefix("file:") {
            RemoteImage(url: url, fill: false).frame(width: size, height: size)
        } else if Self.isSymbolName(icon) {
            Image(systemName: icon).font(.system(size: size * 0.9, weight: .semibold)).foregroundColor(color).frame(width: size, height: size)
        } else {
            Text(icon).font(.system(size: size * 0.9)).frame(width: size, height: size)
        }
    }

    /// SF Symbol names are lowercase ASCII words joined by dots ("checkmark.circle.fill").
    static func isSymbolName(_ s: String) -> Bool {
        !s.isEmpty && s.unicodeScalars.allSatisfy { ("a"..."z").contains($0) || ("0"..."9").contains($0) || $0 == "." }
    }
}
