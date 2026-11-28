import SwiftUI
import HorseKitCore

/// The plan picker: stacked rows, compact rows, side-by-side cards, or one plan on its own.
struct PlansBlockView: View {
    let block: PaywallBlock.Plans
    @ObservedObject var model: PaywallModel

    private var t: PaywallTheme { model.theme }

    var body: some View {
        let plans = model.plans(block)
        if block.style == .cards {
            HStack(spacing: 10) {
                ForEach(plans) { card($0).frame(maxWidth: .infinity, maxHeight: .infinity) }
            }
            .fixedSize(horizontal: false, vertical: true)
            .padding(.top, hasBadge(plans) ? 8 * badgeScale : 0)
        } else {
            VStack(spacing: block.style == .compact ? 8 : 10) {
                ForEach(plans) { row($0) }
            }
            .padding(.top, hasBadge(plans) ? 8 * badgeScale : 0)
        }
    }

    /// Whether a badge rides the top edge, which needs room above the plans; an inline one doesn't.
    private func hasBadge(_ plans: [PaywallPackage]) -> Bool { !inlineBadge && plans.contains { labels($0).badge != nil } }

    /// Badges on the name's line instead of the edge. Rows only: a card is too narrow for both.
    private var inlineBadge: Bool { block.badgePosition == .inline && block.style != .cards }

    /// The plan's labels, with its offer's texts when this person can still take the offer.
    private func labels(_ p: PaywallPackage) -> PaywallBlock.PlanLabels { block.labels(for: p.id, offer: p.product.offer) }

    private struct Words { var title, subtitle, price, caption, badge: String; var badgeColor: Color }
    private func words(_ p: PaywallPackage) -> Words {
        let l = labels(p)
        let say = { (k: String?) in model.text(k, about: p.id) }
        return Words(title: say(l.title), subtitle: say(l.subtitle), price: say(l.price), caption: say(l.priceCaption), badge: say(l.badge), badgeColor: t.color(l.badgeColor, "badge"))
    }

    private func isSelected(_ p: PaywallPackage) -> Bool { block.style == .single || model.selectedID == p.id }

    private var titleColor: Color { t.color(block.titleColor, "text") }

    private func row(_ p: PaywallPackage) -> some View {
        let w = words(p)
        let sel = isSelected(p)
        let compact = block.style == .compact
        let stacked = block.layout == .stacked
        let radius = compact ? min(t.cornerRadius, 12) : t.cornerRadius
        return Button { model.select(p.id) } label: {
            HStack(spacing: stacked ? 14 : 12) {
                if block.showRadio && block.style != .single { radio(sel) }
                if stacked { stackedWords(w, compact: compact) } else { splitWords(w, compact: compact) }
            }
            .padding(.vertical, compact ? 9 : 13)
            // A badge straddles the top edge over the price: give the price room under it. Stacked,
            // the words are on the other side; inline, it is beside the name.
            .padding(.top, w.badge.isEmpty || stacked || inlineBadge ? 0 : 7 * badgeScale)
            .padding(.horizontal, compact ? 14 : 16)
            .frame(maxWidth: .infinity)
            .background(cell(selected: sel, radius: radius))
            .overlay(badge(w), alignment: .topTrailing)
            .contentShape(Rectangle())
        }
        .buttonStyle(PlanButtonStyle())
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(sel ? [.isSelected] : [])
    }

    /// Name on the left, price on the right.
    @ViewBuilder private func splitWords(_ w: Words, compact: Bool) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            title(w, font: t.font(compact ? .subheadline : .headline))
            if !w.subtitle.isEmpty { MarkdownText(w.subtitle).font(t.font(.footnote)).foregroundColor(t.secondaryText) }
        }
        .multilineTextAlignment(.leading)
        Spacer(minLength: 8)
        VStack(alignment: .trailing, spacing: 2) {
            MarkdownText(w.price).font(t.font(compact ? .subheadline : .headline, weight: .bold)).foregroundColor(t.text)
            if !w.caption.isEmpty { MarkdownText(w.caption).font(t.font(.caption)).foregroundColor(t.secondaryText) }
        }
        .multilineTextAlignment(.trailing)
    }

    /// Name, then what is paid in big type, then what follows it — one column on the left.
    @ViewBuilder private func stackedWords(_ w: Words, compact: Bool) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            title(w, font: t.font(compact ? .footnote : .subheadline, weight: .bold))
            if !w.price.isEmpty {
                MarkdownText(w.price).font(t.font(compact ? .headline : .title3, weight: .heavy)).foregroundColor(t.text)
                    .lineLimit(1).minimumScaleFactor(0.8)
            }
            if !w.caption.isEmpty { MarkdownText(w.caption).font(t.font(compact ? .footnote : .subheadline)).foregroundColor(t.secondaryText) }
            if !w.subtitle.isEmpty { MarkdownText(w.subtitle).font(t.font(.footnote)).foregroundColor(t.secondaryText) }
        }
        .multilineTextAlignment(.leading)
        .fixedSize(horizontal: false, vertical: true)
        Spacer(minLength: 0)
    }

    /// The plan's name, with an inline badge right after it on the same line.
    @ViewBuilder private func title(_ w: Words, font: Font) -> some View {
        if inlineBadge && !w.badge.isEmpty {
            HStack(spacing: 8) {
                MarkdownText(w.title).font(font).foregroundColor(titleColor)
                capsule(w).fixedSize()
            }
        } else {
            MarkdownText(w.title).font(font).foregroundColor(titleColor)
        }
    }

    private func card(_ p: PaywallPackage) -> some View {
        let w = words(p)
        let sel = isSelected(p)
        return Button { model.select(p.id) } label: {
            VStack(spacing: 2) {
                MarkdownText(w.title).font(t.font(.subheadline, weight: .semibold)).foregroundColor(titleColor)
                MarkdownText(w.price).font(t.font(.title2, weight: .bold)).foregroundColor(t.text).minimumScaleFactor(0.7).lineLimit(1)
                if !w.caption.isEmpty { MarkdownText(w.caption).font(t.font(.caption)).foregroundColor(t.secondaryText) }
                if !w.subtitle.isEmpty { MarkdownText(w.subtitle).font(t.font(.caption)).foregroundColor(t.secondaryText) }
            }
            .multilineTextAlignment(.center)
            .padding(.top, 18).padding(.horizontal, 8).padding(.bottom, 12)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .background(cell(selected: sel, radius: t.cornerRadius))
            .overlay(badge(w), alignment: .top)
            .contentShape(Rectangle())
        }
        .buttonStyle(PlanButtonStyle())
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(sel ? [.isSelected] : [])
    }

    /// Selected: a 2 pt border in the selected colour over an 8% wash of it. Otherwise the surface
    /// with a hairline — the dashboard's preview, to the point.
    private func cell(selected: Bool, radius: CGFloat) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        let selectedColor = t.color("selected", "accent")
        return ZStack {
            shape.fill(selected ? (block.selectedFill.map { t.color($0, "selected") } ?? selectedColor.opacity(0.08)) : t.color("surface", "#F2F2F7"))
            shape.strokeBorder(selected ? selectedColor : t.color("border", "#E2E2E8"), lineWidth: selected ? 2 : 1)
        }
        .animation(.easeOut(duration: 0.15), value: selected)
    }

    private func radio(_ on: Bool) -> some View {
        let c = t.color("selected", "accent")
        return ZStack {
            Circle().strokeBorder(on ? c : t.color("border", "#E2E2E8"), lineWidth: 2)
            if on {
                Circle().fill(c)
                Image(systemName: "checkmark").font(.system(size: 11, weight: .black)).foregroundColor(.white)
            }
        }
        .frame(width: 22, height: 22)
    }

    /// Riding the card's top edge, half above it (the dashboard draws it there): centred on
    /// cards, at the trailing end of a row. An offset rather than an alignment guide — the guide
    /// was lost in the overlay and left the badge inside the card. The type is 11 pt unless the
    /// design sets its own, so the badge is about 18 pt tall and rises by `badgeScale` with it.
    @ViewBuilder private func badge(_ w: Words) -> some View {
        if !w.badge.isEmpty && !inlineBadge {
            capsule(w)
                .offset(y: -Self.badgeLift * badgeScale)
                .padding(.trailing, block.style == .cards ? 0 : 14)
        }
    }

    /// The badge itself, wherever it sits: its words on a capsule of its colour.
    private func capsule(_ w: Words) -> some View {
        MarkdownText(w.badge)
            .font(.system(size: CGFloat(block.badgeFont?.size ?? 11), weight: PaywallTheme.weight(block.badgeFont?.weight ?? .heavy)))
            .lineLimit(1)
            .foregroundColor(t.color("onBadge", "#FFFFFF"))
            .padding(.horizontal, 9).padding(.vertical, 2)
            .background(Capsule().fill(w.badgeColor))
    }

    /// Half a badge: how far it rises above the card's top edge.
    static let badgeLift: CGFloat = 10
    /// A badge's size against the usual 11 pt, for the room an edge badge takes.
    private var badgeScale: CGFloat { CGFloat(block.badgeFont?.size ?? 11) / 11 }
}

/// A plan dims a touch while pressed, like a list row.
struct PlanButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.opacity(configuration.isPressed ? 0.75 : 1)
    }
}
