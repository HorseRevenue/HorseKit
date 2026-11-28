import SwiftUI
import HorseKitCore

/// The auto-renewal disclosure and the links App Review looks for: Restore, Terms, Privacy — plus
/// Redeem code, Manage subscription, and a "Not now" that closes.
struct LegalBlockView: View {
    let block: PaywallBlock.Legal
    @ObservedObject var model: PaywallModel

    var body: some View {
        let t = model.theme
        let color = t.color(block.color, "secondaryText")
        VStack(spacing: 6) {
            if let d = block.disclosure {
                MarkdownText(model.text(d))
                    .font(t.font(.caption))
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack(spacing: 0) {
                if let note = block.note {
                    // "Secured with Apple": words, not a link, ahead of the links.
                    HStack(spacing: 4) {
                        if let icon = block.noteIcon { TextIcon(icon: icon, font: t.font(.footnote), size: 13, color: color) }
                        MarkdownText(model.text(note))
                    }
                    .padding(.trailing, links.isEmpty ? 0 : 12)
                }
                ForEach(Array(links.enumerated()), id: \.element) { i, link in
                    if i > 0 { Text("·").opacity(0.7).padding(.horizontal, 7) }
                    button(link)
                }
            }
            .font(t.font(.footnote))
            .lineLimit(1)
            .minimumScaleFactor(0.75)
        }
        .foregroundColor(color)
        .frame(maxWidth: .infinity)
    }

    /// The links this platform can do something with.
    private var links: [PaywallBlock.Legal.Link] {
        block.links.filter { link in
            switch link {
            case .terms: return block.termsURL != nil
            case .privacy: return block.privacyURL != nil
            case .redeem: return LegalActions.canRedeem
            default: return true
            }
        }
    }

    private func label(_ link: PaywallBlock.Legal.Link) -> String {
        let own = model.text(block.labels[link])
        if !own.isEmpty { return own }
        switch link {
        case .restore: return "Restore"
        case .terms: return "Terms"
        case .privacy: return "Privacy"
        case .redeem: return "Redeem code"
        case .manage: return "Manage"
        case .close: return "Not now"
        }
    }

    @ViewBuilder private func button(_ link: PaywallBlock.Legal.Link) -> some View {
        Button {
            switch link {
            case .restore: model.perform(.restore)
            case .terms: if let u = block.termsURL { model.perform(.open(u)) }
            case .privacy: if let u = block.privacyURL { model.perform(.open(u)) }
            case .manage: model.perform(.manage)
            case .redeem: model.perform(.redeem)
            case .close: model.onClose()
            }
        } label: {
            ZStack {
                Text(label(link)).opacity(link == .restore && model.busy == .restoring ? 0 : 1)
                if link == .restore && model.busy == .restoring { ProgressView().scaleEffect(0.7) }
            }
            .frame(minHeight: 28)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(model.busy != nil && link != .close)
    }
}

/// What the platform's App Store sheets can do.
enum LegalActions {
    static var canRedeem: Bool {
        #if os(iOS) && !targetEnvironment(macCatalyst)
        if #available(iOS 16.0, *) { return true }
        #endif
        return false
    }

    static let manageURL = URL(string: "https://apps.apple.com/account/subscriptions")!
}
