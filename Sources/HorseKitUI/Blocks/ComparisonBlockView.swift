import SwiftUI
import HorseKitCore

/// Free against Pro, row by row, with one column lit in the accent colour.
struct ComparisonBlockView: View {
    let block: PaywallBlock.Comparison
    @ObservedObject var model: PaywallModel

    var body: some View {
        let t = model.theme
        let border = t.color("border", "#E2E2E8")
        let shape = RoundedRectangle(cornerRadius: t.cornerRadius, style: .continuous)
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                Color.clear.frame(maxWidth: .infinity, maxHeight: 1)
                ForEach(Array(block.columns.enumerated()), id: \.offset) { i, key in
                    Text(model.text(key)).font(.system(size: 13, weight: .bold)).foregroundColor(i == block.highlightColumn ? t.accent : t.secondaryText)
                        .lineLimit(1).minimumScaleFactor(0.7).frame(width: 72)
                }
            }
            .padding(.horizontal, 14).padding(.top, 10).padding(.bottom, 6)
            ForEach(Array(block.rows.enumerated()), id: \.offset) { _, row in
                border.frame(height: 1)
                HStack(spacing: 0) {
                    MarkdownText(model.text(row.label)).font(t.font(.subheadline)).foregroundColor(t.text).frame(maxWidth: .infinity, alignment: .leading).fixedSize(horizontal: false, vertical: true)
                    ForEach(block.columns.indices, id: \.self) { col in cell(row.values.indices.contains(col) ? row.values[col] : .check(false), col: col).frame(width: 72) }
                }
                .padding(.horizontal, 14).padding(.vertical, 10)
                .accessibilityElement(children: .combine)
            }
        }
        .background(shape.fill(t.color("surface", "#F2F2F7")))
        .overlay(shape.strokeBorder(border, lineWidth: 1))
        .clipShape(shape)
    }

    @ViewBuilder private func cell(_ v: PaywallBlock.Comparison.Value, col: Int) -> some View {
        let t = model.theme
        let lit = col == block.highlightColumn
        switch v {
        case .check(true): Image(systemName: "checkmark").font(.system(size: 15, weight: .bold)).foregroundColor(lit ? t.accent : t.text).accessibilityLabel("✓")
        case .check(false): Text("—").font(.system(size: 15, weight: .bold)).foregroundColor(t.secondaryText).accessibilityLabel("—")
        case .text(let key): Text(model.text(key)).font(t.font(.subheadline, weight: lit ? .semibold : .regular)).foregroundColor(lit ? t.accent : t.text).lineLimit(1).minimumScaleFactor(0.7)
        }
    }
}
