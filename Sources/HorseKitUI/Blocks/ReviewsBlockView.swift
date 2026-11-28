import SwiftUI
import HorseKitCore

/// The rating and what people said: cards in a row to swipe through, or stacked.
struct ReviewsBlockView: View {
    let block: PaywallBlock.Reviews
    @ObservedObject var model: PaywallModel

    private var t: PaywallTheme { model.theme }
    private var star: Color { t.color(block.starColor, "#FFB800") }

    var body: some View {
        VStack(spacing: 10) {
            if block.rating != nil || block.ratingText != nil { header }
            if block.style == .carousel {
                // Edge to edge, so the next card peeks in from the side.
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(alignment: .top, spacing: 10) { ForEach(Array(block.items.enumerated()), id: \.offset) { card($0.element).frame(width: 260) } }
                        .padding(.horizontal, CGFloat(model.design.layout.padding))
                }
                .padding(.horizontal, -CGFloat(model.design.layout.padding))
            } else {
                VStack(spacing: 10) { ForEach(Array(block.items.enumerated()), id: \.offset) { card($0.element) } }
            }
        }
    }

    private var header: some View {
        VStack(spacing: 2) {
            if let r = block.rating {
                HStack(spacing: 6) {
                    Text(r.formatted(.number.precision(.fractionLength(1)).locale(model.locale))).font(t.font(.title2, weight: .bold)).foregroundColor(t.text)
                    stars(Int(r.rounded()), size: 17)
                }
            }
            if let text = block.ratingText { MarkdownText(model.text(text)).font(t.font(.footnote)).foregroundColor(t.secondaryText) }
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
    }

    private func stars(_ n: Int, size: CGFloat) -> some View {
        HStack(spacing: 2) { ForEach(0..<max(0, min(5, n)), id: \.self) { _ in Image(systemName: "star.fill").font(.system(size: size * 0.8)) } }
            .foregroundColor(star)
            .accessibilityHidden(true)
    }

    private func card(_ r: PaywallBlock.Reviews.Item) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            stars(r.stars, size: 13)
            MarkdownText(model.text(r.quote)).font(t.font(.subheadline)).foregroundColor(t.text).fixedSize(horizontal: false, vertical: true)
            if let a = r.author { MarkdownText(model.text(a)).font(t.font(.caption)).foregroundColor(t.secondaryText) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, 12).padding(.horizontal, 14)
        .background(RoundedRectangle(cornerRadius: t.cornerRadius, style: .continuous).fill(t.color("surface", "#F2F2F7")))
        .overlay(RoundedRectangle(cornerRadius: t.cornerRadius, style: .continuous).strokeBorder(t.color("border", "#E2E2E8"), lineWidth: 1))
        .accessibilityElement(children: .combine)
    }
}
