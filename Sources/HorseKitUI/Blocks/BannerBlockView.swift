import SwiftUI
@_spi(HorseKitUI) import HorseKitCore

/// A strip or a pill ("🔥 70% off today"), with a countdown that starts the first time this install
/// sees it and keeps running across launches — an offer that restarts on every visit isn't one.
struct BannerBlockView: View {
    let block: PaywallBlock.Banner
    let blockId: String
    @ObservedObject var model: PaywallModel

    var body: some View {
        if let timer = block.timer {
            let start = model.memory.timerStart(offeringId: model.paywall.offeringId, blockId: blockId)
            let end = start.addingTimeInterval(TimeInterval(timer.minutes * 60))
            TimelineView(.periodic(from: Date(), by: 1)) { tl in
                let left = end.timeIntervalSince(tl.date)
                if left > 0 || !timer.hideWhenExpired { banner(countdown: PaywallWords.countdown(left)) }
            }
        } else {
            banner(countdown: nil)
        }
    }

    @ViewBuilder private func banner(countdown: String?) -> some View {
        let t = model.theme
        let fg = t.color(block.textColor, "onAccent")
        let inner = HStack(spacing: 8) {
            if let icon = block.icon { PaywallIcon(icon: icon, color: fg, size: 16) }
            MarkdownText(model.text(block.text, countdown: countdown)).monospacedDigit()
        }
        .foregroundColor(fg)
        .multilineTextAlignment(.center)
        if block.style == .pill {
            inner.font(.system(size: 14, weight: .semibold))
                .padding(.vertical, 6).padding(.horizontal, 14)
                .background(t.fill(block.fill, "accent").clipShape(Capsule()))
                .frame(maxWidth: .infinity)
        } else {
            inner.font(t.font(.subheadline, weight: .semibold))
                .padding(.vertical, 9).padding(.horizontal, 14)
                .frame(maxWidth: .infinity)
                .background(t.fill(block.fill, "accent").clipShape(RoundedRectangle(cornerRadius: min(t.cornerRadius, 14), style: .continuous)))
        }
    }
}
