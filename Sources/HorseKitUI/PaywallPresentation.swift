import SwiftUI
import HorseKitCore

extension View {
    /// Presents the paywall for `placement` (the current offering's without one) while
    /// `isPresented` is true: full screen on iPhone and iPad, a sheet elsewhere.
    public func presentPaywall(isPresented: Binding<Bool>, placement: String? = nil) -> some View {
        modifier(PaywallPresenter(isPresented: isPresented, placement: placement))
    }

    /// Presents the paywall whenever the user lacks `requiredEntitlement`, and takes it away once
    /// they have it (a purchase, a restore, a code). Waits for Horse to know who the user is, so a
    /// subscriber never sees it flash past at launch.
    public func presentPaywallIfNeeded(requiredEntitlement: String, placement: String? = nil) -> some View {
        modifier(EntitlementGate(entitlement: requiredEntitlement, placement: placement))
    }
}

private struct PaywallPresenter: ViewModifier {
    @Binding var isPresented: Bool
    let placement: String?

    func body(content: Content) -> some View {
        #if os(iOS)
        content.fullScreenCover(isPresented: $isPresented) { paywall }
        #else
        content.sheet(isPresented: $isPresented) { paywall }
        #endif
    }

    @ViewBuilder private var paywall: some View {
        if let placement { PaywallView(placement: placement) } else { PaywallView() }
    }
}

private struct EntitlementGate: ViewModifier {
    let entitlement: String
    let placement: String?
    @State private var show = false

    func body(content: Content) -> some View {
        content
            .presentPaywall(isPresented: $show, placement: placement)
            .task {
                guard Horse.isConfigured else { return }
                if Horse.shared.customerInfo == nil { _ = try? await Horse.shared.customerInfo() }
                show = !Horse.shared.isEntitled(entitlement)
                for await info in Horse.shared.customerInfoStream {
                    show = !info.isEntitled(entitlement)
                }
            }
    }
}
