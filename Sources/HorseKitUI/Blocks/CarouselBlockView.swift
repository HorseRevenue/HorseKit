import SwiftUI
import HorseKitCore

/// Pictures: one at a time with dots (advancing on its own, swipeable), or a strip that drifts by.
/// Reduce Motion stops both: the pages wait for a swipe, the strip becomes one to scroll.
struct CarouselBlockView: View {
    let block: PaywallBlock.Carousel
    @ObservedObject var model: PaywallModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var page = 0

    var body: some View {
        if block.style == .marquee { marquee } else { paged }
    }

    private var height: CGFloat { CGFloat(block.height) }
    private var radius: CGFloat { CGFloat(block.cornerRadius) }

    private var paged: some View {
        VStack(spacing: 8) {
            ZStack {
                ForEach(Array(block.images.enumerated()), id: \.offset) { i, url in
                    RemoteImage(url: url)
                        .frame(height: height)
                        .frame(maxWidth: .infinity)
                        .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
                        .opacity(i == page ? 1 : 0)
                }
            }
            .frame(height: height)
            .contentShape(Rectangle())
            .horizontalSwipe { move($0) }
            if block.images.count > 1 {
                HStack(spacing: 6) {
                    ForEach(block.images.indices, id: \.self) { i in Circle().fill(model.theme.text).opacity(i == page ? 0.9 : 0.25).frame(width: 7, height: 7) }
                }
            }
        }
        .task(id: reduceMotion) {
            guard !reduceMotion, block.autoAdvanceSeconds > 0, block.images.count > 1 else { return }
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: UInt64(block.autoAdvanceSeconds * 1_000_000_000))
                if !Task.isCancelled { move(1) }
            }
        }
    }

    private func move(_ by: Int) {
        withAnimation(.easeInOut(duration: 0.35)) { page = (page + by + block.images.count) % block.images.count }
    }

    /// Phone-screenshot tiles, the usual content of a strip.
    private var tileWidth: CGFloat { height * 0.62 }

    @ViewBuilder private var marquee: some View {
        let pad = CGFloat(model.design.layout.padding)
        if reduceMotion {
            ScrollView(.horizontal, showsIndicators: false) { strip(block.images).padding(.horizontal, pad) }
                .padding(.horizontal, -pad)
        } else {
            let setWidth = CGFloat(block.images.count) * (tileWidth + 10)
            let duration = Double(max(8, block.images.count * 5))
            // The strip is far wider than the screen. Drawn as an overlay of a box the screen sizes,
            // its width never reaches the layout — as a child it widened the whole column and pushed
            // centred text off the edge.
            Color.clear
                .frame(maxWidth: .infinity)
                .frame(height: height)
                .overlay(alignment: .leading) {
                    TimelineView(.animation) { timeline in
                        let elapsed = timeline.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: duration)
                        strip(block.images + block.images)
                            .fixedSize()
                            .offset(x: -setWidth * CGFloat(elapsed / duration))
                    }
                }
                .clipped()
                .padding(.horizontal, -pad)
                .accessibilityHidden(true)
        }
    }

    private func strip(_ images: [URL]) -> some View {
        HStack(spacing: 10) {
            ForEach(Array(images.enumerated()), id: \.offset) { _, url in
                RemoteImage(url: url).frame(width: tileWidth, height: height).clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
            }
        }
    }
}

extension View {
    /// A left or right swipe (+1 / −1). tvOS has no drag gesture: nothing there.
    @ViewBuilder func horizontalSwipe(_ action: @escaping (Int) -> Void) -> some View {
        #if os(tvOS)
        self
        #else
        gesture(DragGesture(minimumDistance: 20).onEnded { g in
            guard abs(g.translation.width) > 30 else { return }
            action(g.translation.width < 0 ? 1 : -1)
        })
        #endif
    }
}
