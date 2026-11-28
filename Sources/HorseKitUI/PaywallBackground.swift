import SwiftUI
import HorseKitCore

/// Behind everything, edge to edge: a colour, a gradient, a picture or a looping video (with an
/// overlay that keeps text readable), or the app's own view.
struct PaywallBackground: View {
    let background: PaywallDesign.Background
    let theme: PaywallTheme
    @Environment(\.paywallComponents) private var components

    var body: some View {
        ZStack {
            switch background {
            case .color(let c): theme.color(c, "background")
            case .gradient(let g): theme.gradient(g)
            case .image(let url, let fill, let overlay):
                theme.background
                Color.clear.overlay(RemoteImage(url: url, fill: fill)).clipped()
                overlayView(overlay)
            case .video(let url, let poster, let overlay):
                theme.background
                Color.clear.overlay(LoopingVideo(url: url, poster: poster)).clipped()
                overlayView(overlay)
            case .custom(let component, let props):
                theme.background
                if let make = components[component] { make(props) }
            }
        }
        .accessibilityHidden(true)
    }

    /// "bottom": clear over the top quarter, then darkening to the overlay colour at the bottom
    /// (where the text sits); "top" the other way round; "none" the same all over.
    @ViewBuilder private func overlayView(_ o: PaywallDesign.Overlay?) -> some View {
        if let o {
            let c = theme.color(o.color, "#000000").opacity(o.opacity)
            switch o.fade {
            case .none: c
            case .bottom: LinearGradient(stops: [.init(color: c.opacity(0), location: 0.25), .init(color: c, location: 1)], startPoint: .top, endPoint: .bottom)
            case .top: LinearGradient(stops: [.init(color: c.opacity(0), location: 0.25), .init(color: c, location: 1)], startPoint: .bottom, endPoint: .top)
            }
        }
    }
}
