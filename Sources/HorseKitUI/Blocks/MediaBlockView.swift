import SwiftUI
import HorseKitCore

/// An image or a looping video. Full-bleed and first, it also runs up under the status bar
/// (`extraTop`), so the hero starts at the top of the glass.
struct MediaBlockView: View {
    let block: PaywallBlock.Media
    @ObservedObject var model: PaywallModel
    var extraTop: CGFloat = 0

    var body: some View {
        let radius = block.fullBleed ? 0 : CGFloat(block.cornerRadius)
        frame
            .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
            .mask(fadeMask)
            .accessibilityElement()
            .accessibilityLabel(model.text(block.alt))
            .accessibilityHidden(block.alt == nil)
    }

    @ViewBuilder private var frame: some View {
        if let ratio = block.aspectRatio, ratio > 0 {
            // As wide as `height × ratio` allows, never wider than the column.
            Color.clear
                .aspectRatio(ratio, contentMode: .fit)
                .overlay(media)
                .frame(maxWidth: block.fullBleed ? .infinity : CGFloat(block.height * ratio))
                .frame(maxWidth: .infinity)
        } else {
            Color.clear.frame(height: CGFloat(block.height) + extraTop).overlay(media)
        }
    }

    @ViewBuilder private var media: some View {
        switch block.kind {
        case .image: RemoteImage(url: block.url, fill: block.fill)
        case .video: LoopingVideo(url: block.url, poster: block.poster, fill: block.fill, loop: block.loop)
        }
    }

    @ViewBuilder private var fadeMask: some View {
        if block.fade {
            LinearGradient(stops: [.init(color: .black, location: 0), .init(color: .black, location: 0.55), .init(color: .clear, location: 1)], startPoint: .top, endPoint: .bottom)
        } else {
            Color.black
        }
    }
}
