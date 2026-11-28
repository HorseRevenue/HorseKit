import SwiftUI
import HorseKitCore

/// What Pro gives: a list, a compact checklist, a grid of tiles, or a trial's timeline.
struct FeaturesBlockView: View {
    let block: PaywallBlock.Features
    @ObservedObject var model: PaywallModel

    private var t: PaywallTheme { model.theme }
    private var iconColor: Color { t.color(block.iconColor, "accent") }

    var body: some View {
        switch block.style {
        case .grid: grid
        case .timeline: timeline
        case .list, .checklist: list(compact: block.style == .checklist)
        }
    }

    private func list(compact: Bool) -> some View {
        VStack(alignment: .leading, spacing: compact ? 10 : 14) {
            ForEach(Array(block.items.enumerated()), id: \.offset) { _, item in
                HStack(alignment: item.subtitle == nil ? .center : .top, spacing: 12) {
                    if let icon = item.icon {
                        if let bg = block.iconBackground {
                            // A small icon in a tinted circle, the circle the size the bare icon would be.
                            PaywallIcon(icon: icon, color: iconColor, size: 16)
                                .frame(width: 30, height: 30)
                                .background(Circle().fill(t.color(bg, "surface")))
                        } else {
                            PaywallIcon(icon: icon, color: iconColor, size: compact ? 20 : 26)
                        }
                    }
                    VStack(alignment: .leading, spacing: 2) {
                        MarkdownText(model.text(item.title)).font(t.font(compact ? .body : .headline)).foregroundColor(t.text)
                        if let s = item.subtitle { MarkdownText(model.text(s)).font(t.font(.subheadline)).foregroundColor(t.secondaryText) }
                    }
                    .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        // Centred: the column of rows sits in the middle, its rows still read from the left.
        .frame(maxWidth: .infinity, alignment: block.align == .center ? .center : .leading)
        .accessibilityElement(children: .combine)
    }

    private var grid: some View {
        LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
            ForEach(Array(block.items.enumerated()), id: \.offset) { _, item in
                VStack(alignment: .leading, spacing: 4) {
                    if let icon = item.icon { PaywallIcon(icon: icon, color: iconColor, size: 26) }
                    MarkdownText(model.text(item.title)).font(t.font(.subheadline, weight: .semibold)).foregroundColor(t.text)
                    if let s = item.subtitle { MarkdownText(model.text(s)).font(t.font(.caption)).foregroundColor(t.secondaryText) }
                }
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .padding(12)
                .background(RoundedRectangle(cornerRadius: t.cornerRadius, style: .continuous).fill(t.color("surface", "#F2F2F7")))
                .overlay(RoundedRectangle(cornerRadius: t.cornerRadius, style: .continuous).stroke(t.color("border", "#E2E2E8"), lineWidth: 1))
            }
        }
    }

    /// "Today → a reminder → billed": each step's dot on a rail, the first one lit.
    private var timeline: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(block.items.enumerated()), id: \.offset) { i, item in
                HStack(alignment: .top, spacing: 12) {
                    VStack(spacing: 2) {
                        ZStack {
                            Circle().fill(i == 0 ? iconColor : iconColor.opacity(0.18))
                            if let icon = item.icon { PaywallIcon(icon: icon, color: i == 0 ? t.color("onAccent", "#FFFFFF") : iconColor, size: 16) }
                        }
                        .frame(width: 32, height: 32)
                        if i < block.items.count - 1 {
                            RoundedRectangle(cornerRadius: 2)
                                .fill(LinearGradient(colors: [iconColor, iconColor.opacity(0.2)], startPoint: .top, endPoint: .bottom))
                                .frame(width: 4)
                                .frame(minHeight: 18, maxHeight: .infinity)
                        }
                    }
                    .frame(width: 34)
                    VStack(alignment: .leading, spacing: 2) {
                        MarkdownText(model.text(item.title)).font(t.font(.headline)).foregroundColor(t.text)
                        if let s = item.subtitle { MarkdownText(model.text(s)).font(t.font(.subheadline)).foregroundColor(t.secondaryText) }
                    }
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.bottom, 14)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .fixedSize(horizontal: false, vertical: true)
            }
        }
        .accessibilityElement(children: .combine)
    }
}
