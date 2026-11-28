import SwiftUI
import HorseKitCore

// MARK: - What the app hands a paywall: its own views, and what to do when things happen
//
// Environment values rather than initializer arguments, so they can be set anywhere above the
// paywall — once at the root for an app-wide mascot, or on the one `PaywallView` that needs it.

/// Draws a `custom` block (or a custom background) from the props the dashboard gave it.
public typealias PaywallComponentBuilder = @MainActor ([String: JSONValue]) -> AnyView

struct PaywallComponentsKey: EnvironmentKey { static let defaultValue: [String: PaywallComponentBuilder] = [:] }

/// A purchase made on a paywall, as the app hears of it: what was bought and from where, for the
/// app's own reports (an ad network wants the plan and whether a trial started).
public struct PaywallPurchase: Sendable {
    public let customerInfo: CustomerInfo
    /// The offering's package that was bought.
    public let packageId: String
    /// The product as the paywall showed it when it was bought — its intro offer, and whether this
    /// person could still take it.
    public let product: PaywallProductInfo
    /// Where in the app the paywall was opened, if it was said.
    public let placement: String?

    public init(customerInfo: CustomerInfo, packageId: String, product: PaywallProductInfo, placement: String?) {
        self.customerInfo = customerInfo; self.packageId = packageId; self.product = product; self.placement = placement
    }

    /// The purchase started a free trial: the plan has one and this person could still take it.
    public var startedFreeTrial: Bool { product.offer == .trial }
    /// The purchase started a paid introductory price (pay as you go, or up front).
    public var startedIntroOffer: Bool { product.offer == .intro }
    /// The purchase used a win-back offer (`product.winBack`): someone who had left came back.
    public var startedWinBackOffer: Bool { product.offer == .winBack }
}

struct PaywallHandlers {
    var planSelected: (@MainActor (String) -> Void)?
    var purchaseCompleted: (@MainActor (CustomerInfo) -> Void)?
    var purchased: (@MainActor (PaywallPurchase) -> Void)?
    var restoreCompleted: (@MainActor (CustomerInfo) -> Void)?
    var purchaseFailed: (@MainActor (Error) -> Void)?
    var dismiss: (@MainActor () -> Void)?
}
struct PaywallHandlersKey: EnvironmentKey { static let defaultValue = PaywallHandlers() }
struct PaywallColorsKey: EnvironmentKey { static let defaultValue: [String: Color] = [:] }
struct PaywallFollowsDeviceAppearanceKey: EnvironmentKey { static let defaultValue = false }
struct PaywallIsSplitKey: EnvironmentKey { static let defaultValue = false }

extension EnvironmentValues {
    var paywallComponents: [String: PaywallComponentBuilder] {
        get { self[PaywallComponentsKey.self] }
        set { self[PaywallComponentsKey.self] = newValue }
    }
    var paywallHandlers: PaywallHandlers {
        get { self[PaywallHandlersKey.self] }
        set { self[PaywallHandlersKey.self] = newValue }
    }
    var paywallColors: [String: Color] {
        get { self[PaywallColorsKey.self] }
        set { self[PaywallColorsKey.self] = newValue }
    }
    var paywallFollowsDeviceAppearance: Bool {
        get { self[PaywallFollowsDeviceAppearanceKey.self] }
        set { self[PaywallFollowsDeviceAppearanceKey.self] = newValue }
    }
    /// True in the background of a paywall split on a wide screen (`layout.wide: split`), where
    /// it fills one half beside the page. An app's own background view can read it to fill its
    /// half instead of showing itself whole.
    public var paywallIsSplit: Bool {
        get { self[PaywallIsSplitKey.self] }
        set { self[PaywallIsSplitKey.self] = newValue }
    }
}

extension View {
    /// The view for the `custom` blocks (and custom backgrounds) named `component` in the dashboard
    /// — a mascot, a special animation, anything the app draws itself. It gets the props the
    /// dashboard set on the block. A component nobody registered leaves its space empty.
    ///
    /// ```swift
    /// PaywallView(placement: "onboarding")
    ///     .paywallComponent("mascot") { props in MascotView(mood: props["mood"]?.stringValue ?? "happy") }
    /// ```
    public func paywallComponent<V: View>(_ component: String, @ViewBuilder _ view: @escaping @MainActor ([String: JSONValue]) -> V) -> some View {
        transformEnvironment(\.paywallComponents) { $0[component] = { AnyView(view($0)) } }
    }

    /// Replaces the design's theme colours by name — `background`, `text`, `secondaryText`,
    /// `accent`, `onAccent`, `surface`, `border`, `selected`, `badge`, `onBadge` — for an app whose
    /// look follows a setting of its own (a theme the person picked). Names left out keep the
    /// design's colour, and a design colour that names another ("selected": "accent") follows the
    /// app's colour for that one.
    ///
    /// ```swift
    /// PaywallView(placement: "settings")
    ///     .paywallColors(["background": palette.background, "accent": palette.accentDeep])
    /// ```
    public func paywallColors(_ colors: [String: Color]) -> some View {
        transformEnvironment(\.paywallColors) { $0.merge(colors) { _, new in new } }
    }

    /// Draws the paywall in the device's light or dark instead of the design's `theme.appearance`,
    /// for an app whose `paywallColors` change with it: the paywall then matches the screens
    /// around it. Without it a design made light stays light on a phone in dark mode, and turns
    /// whatever shares its screen (an onboarding it slides in from) light too.
    public func paywallFollowsDeviceAppearance(_ follows: Bool = true) -> some View {
        environment(\.paywallFollowsDeviceAppearance, follows)
    }

    /// The person picked a plan (not the one selected when the paywall opened) — the package id.
    /// For the app's own touch: a sound, an animation.
    public func onPlanSelected(_ action: @escaping @MainActor (String) -> Void) -> some View {
        transformEnvironment(\.paywallHandlers) { $0.planSelected = action }
    }

    /// After a purchase made on the paywall went through.
    public func onPurchaseCompleted(_ action: @escaping @MainActor (CustomerInfo) -> Void) -> some View {
        transformEnvironment(\.paywallHandlers) { $0.purchaseCompleted = action }
    }

    /// After a purchase made on the paywall went through, with what was bought: the package, the
    /// product as shown (did a trial start?), the placement. Both `onPurchaseCompleted`s may be
    /// set; both are called. Name the type in the closure to pick this one:
    ///
    /// ```swift
    /// .onPurchaseCompleted { (purchase: PaywallPurchase) in
    ///     ads.purchased(plan: purchase.packageId, startsTrial: purchase.startedFreeTrial)
    /// }
    /// ```
    // Disfavoured, so `{ _ in … }` written for 1.5 keeps meaning the CustomerInfo one.
    @_disfavoredOverload
    public func onPurchaseCompleted(_ action: @escaping @MainActor (PaywallPurchase) -> Void) -> some View {
        transformEnvironment(\.paywallHandlers) { $0.purchased = action }
    }

    /// After Restore found something to restore.
    public func onRestoreCompleted(_ action: @escaping @MainActor (CustomerInfo) -> Void) -> some View {
        transformEnvironment(\.paywallHandlers) { $0.restoreCompleted = action }
    }

    /// A purchase or restore failed (the user cancelling is not a failure). The paywall has
    /// already told the user.
    public func onPurchaseFailed(_ action: @escaping @MainActor (Error) -> Void) -> some View {
        transformEnvironment(\.paywallHandlers) { $0.purchaseFailed = action }
    }

    /// The paywall wants to go away: closed, or done after a purchase. Inside a sheet or a cover
    /// it dismisses itself as well; embedded anywhere else, this is how the app hears of it.
    public func onPaywallDismiss(_ action: @escaping @MainActor () -> Void) -> some View {
        transformEnvironment(\.paywallHandlers) { $0.dismiss = action }
    }
}
