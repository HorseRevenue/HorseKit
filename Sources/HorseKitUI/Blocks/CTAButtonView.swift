import SwiftUI
import HorseKitCore

/// The purchase button: its words follow the selected plan ("Start free trial" / "Continue"), it
/// spins while StoreKit works, and it may pulse, shine or bounce — unless Reduce Motion is on.
struct CTAButtonView: View {
    let block: PaywallBlock.CTA
    @ObservedObject var model: PaywallModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var pulse = false
    @State private var shine: CGFloat = -0.6
    @State private var bounce: CGFloat = 0
    /// How much Dynamic Type grows the headline: a size the design set grows as much.
    @ScaledMetric(relativeTo: .headline) private var typeScale: CGFloat = 1

    var body: some View {
        let t = model.theme
        let font = t.font(block.font, .headline, scale: typeScale)
        let height = CGFloat(block.height)
        let radius = block.cornerRadius.map { CGFloat($0) } ?? min(t.cornerRadius, height / 2)
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        let textColor = t.color(block.textColor, "onAccent")
        let subtitle = model.text(block.subtitle)
        VStack(spacing: 8) {
            Button { model.perform(.purchase) } label: {
                ZStack {
                    if model.busy == .purchasing {
                        ProgressView().progressViewStyle(.circular).tint(textColor)
                    } else {
                        HStack(spacing: 10) {
                            MarkdownText(model.text(block.text))
                                .multilineTextAlignment(.center)
                                .lineLimit(2)
                                .minimumScaleFactor(0.8)
                            if let icon = block.icon { TextIcon(icon: icon, font: t.font(.init(size: block.font?.size, weight: .bold), .headline, scale: typeScale), size: CGFloat(block.font?.size ?? 17), color: textColor) }
                        }
                        .font(font)
                        .foregroundColor(textColor)
                        .padding(.horizontal, 16)
                    }
                }
                .frame(maxWidth: .infinity)
                .frame(height: height)
                .background(t.fill(block.fill, "accent"))
                .overlay(shineBand.clipShape(shape))
                .clipShape(shape)
                .contentShape(shape)
            }
            .buttonStyle(PressStyle())
            .disabled(model.busy != nil || model.selected == nil)
            .scaleEffect(pulse ? 1.035 : 1)
            .offset(y: bounce)
            if !subtitle.isEmpty { subtitleLine(subtitle) }
        }
        .onAppear(perform: animate)
        .task(id: block.animation == .bounce && !reduceMotion) { await bounceLoop() }
    }

    @ViewBuilder private var shineBand: some View {
        if block.animation == .shine && !reduceMotion {
            GeometryReader { g in
                LinearGradient(colors: [.clear, .white.opacity(0.45), .clear], startPoint: .leading, endPoint: .trailing)
                    .frame(width: g.size.width * 0.4)
                    .rotationEffect(.degrees(10))
                    .offset(x: g.size.width * shine)
            }
            .allowsHitTesting(false)
        }
    }

    /// The line under the button, centred as one paragraph, its icon inline at the start (as the
    /// dashboard draws it) so a wrapped line stays centred under the icon too. An image-URL icon
    /// can't sit inside text: it goes beside it.
    @ViewBuilder private func subtitleLine(_ subtitle: String) -> some View {
        let t = model.theme
        let words = Text(MarkdownText.attributed(subtitle, emphasis: nil))
        let iconColor = t.color(block.subtitleIconColor, "secondaryText")
        Group {
            if let icon = block.subtitleIcon, PaywallIcon.isSymbolName(icon) {
                Text(Image(systemName: icon)).foregroundColor(iconColor) + Text("\u{00A0}") + words
            } else if let icon = block.subtitleIcon, !icon.hasPrefix("http") {
                Text(icon) + Text("\u{00A0}") + words
            } else if let icon = block.subtitleIcon {
                HStack(alignment: .firstTextBaseline, spacing: 6) { TextIcon(icon: icon, font: t.font(.footnote), size: 13, color: iconColor); words }
            } else {
                words
            }
        }
        .font(t.font(.footnote))
        .foregroundColor(t.secondaryText)
        .multilineTextAlignment(.center)
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity)
    }

    private func animate() {
        guard !reduceMotion else { return }
        switch block.animation {
        case .pulse:
            withAnimation(.easeInOut(duration: 0.8).repeatForever(autoreverses: true)) { pulse = true }
        case .shine:
            withAnimation(.easeInOut(duration: 1.6).delay(1).repeatForever(autoreverses: false)) { shine = 1.3 }
        case .bounce, .none:
            break
        }
    }

    /// A hop every couple of seconds, not a wobble that never stops.
    private func bounceLoop() async {
        guard block.animation == .bounce, !reduceMotion else { return }
        while !Task.isCancelled {
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            withAnimation(.easeOut(duration: 0.12)) { bounce = -5 }
            try? await Task.sleep(nanoseconds: 120_000_000)
            withAnimation(.interpolatingSpring(stiffness: 300, damping: 9)) { bounce = 0 }
        }
    }
}

struct PressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .opacity(configuration.isPressed ? 0.9 : 1)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}
