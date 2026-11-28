import SwiftUI
import HorseKitCore

struct TextBlockView: View {
    let block: PaywallBlock.Text
    @ObservedObject var model: PaywallModel

    var body: some View {
        let t = model.theme
        let (_, textAlign, frameAlign) = PaywallTheme.alignment(block.align)
        let font = t.font(block.style, weight: block.weight, design: block.font)
        let color = t.color(block.color, "text")
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            if let icon = block.icon { TextIcon(icon: icon, font: font, size: PaywallTheme.size(block.style), color: t.color(block.iconColor ?? block.color, "text")) }
            MarkdownText(model.text(block.text), emphasis: block.emphasisColor.map { t.color($0, "accent") })
                .font(font)
                .foregroundColor(color)
                .multilineTextAlignment(textAlign)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: frameAlign)
    }
}

/// An icon that sits on a line of text: an SF Symbol in the text's own font (so it sizes and
/// aligns like a letter), an emoji or a picture at the text's size.
struct TextIcon: View {
    let icon: String
    let font: Font
    let size: CGFloat
    let color: Color

    var body: some View {
        if PaywallIcon.isSymbolName(icon) {
            Image(systemName: icon).font(font).foregroundColor(color).accessibilityHidden(true)
        } else {
            PaywallIcon(icon: icon, color: color, size: size).alignmentGuide(.firstTextBaseline) { $0[.bottom] - size * 0.2 }.accessibilityHidden(true)
        }
    }
}
