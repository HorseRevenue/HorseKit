import SwiftUI
import HorseKitCore

/// A view the app draws itself (`paywallComponent`). One nobody registered keeps its space empty,
/// so the rest of the layout stays where the designer put it.
///
/// A full-bleed one that comes first grows by the status bar's height (`extraTop`), the same way
/// a hero image does, so the app's view starts at the very top of the screen.
struct CustomBlockView: View {
    let block: PaywallBlock.Custom
    var extraTop: CGFloat = 0
    @Environment(\.paywallComponents) private var components

    var body: some View {
        if let make = components[block.component] {
            make(block.props).frame(height: block.height.map { CGFloat($0) + extraTop }).frame(maxWidth: .infinity)
        } else {
            Color.clear.frame(height: CGFloat(block.height ?? 0) + extraTop)
        }
    }
}
