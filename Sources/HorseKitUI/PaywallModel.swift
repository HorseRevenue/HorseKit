import SwiftUI
import StoreKit
@_spi(HorseKitUI) import HorseKitCore
#if canImport(UIKit)
import UIKit
#endif

/// One plan a paywall can sell: the offering's package id and what the words need to know about
/// its product. Built from a real `Package` by `PaywallView`; made by hand for previews.
public struct PaywallPackage: Identifiable, Sendable {
    public let id: String
    public var product: PaywallProductInfo
    /// What `Horse.shared.purchase(package:)` buys; nil in a preview, where buying is pretend.
    let package: Package?

    public init(id: String, product: PaywallProductInfo) { self.id = id; self.product = product; self.package = nil }
    init(package: Package, product: PaywallProductInfo) { self.id = package.identifier; self.product = product; self.package = package }
}

/// The state of one paywall on screen: which plan is selected, what is being bought, what the
/// texts say about it. Drawn by `PaywallScreen`.
@MainActor
final class PaywallModel: ObservableObject {
    enum Busy: Equatable { case purchasing, restoring }
    struct Alert: Identifiable { let id = UUID(); let title: String; let message: String }
    /// Something a grown-up has to allow first (`behavior.parentalGate`).
    enum GatedAction { case purchase, restore, open(URL), manage, redeem }

    let paywall: Paywall
    let packages: [PaywallPackage]
    let placement: String?
    /// Real purchases through Horse; false for a preview, where buying is pretend.
    let live: Bool
    /// The design's theme, with the app's colours over it (`paywallColors`).
    private(set) var theme: PaywallTheme
    let locale: Locale
    let messages: PaywallMessages
    let memory: PaywallMemory

    @Published private(set) var selectedID: String?
    @Published var busy: Busy?
    @Published var alert: Alert?
    @Published var closeVisible: Bool
    @Published var celebrating = false
    @Published var gate: GatedAction?
    @Published var showManage = false
    @Published var showRedeem = false

    var handlers = PaywallHandlers()
    /// Set by the container: a close, which may open the next paywall instead of dismissing.
    var onClose: () -> Void = {}
    /// Set by the container: the paywall's job is done.
    var onFinish: () -> Void = {}
    var openURL: (URL) -> Void = { _ in }
    var reduceMotion = false

    var design: PaywallDesign { paywall.design }

    init(paywall: Paywall, packages: [PaywallPackage], placement: String?, live: Bool) {
        self.paywall = paywall
        self.packages = Self.applyingWinBack(packages, design: paywall.design)
        self.placement = placement
        self.live = live
        self.theme = PaywallTheme(theme: paywall.design.theme)
        self.locale = Locale(identifier: paywall.locale)
        self.messages = PaywallMessages.forLocale(paywall.locale)
        self.memory = PaywallMemory.current
        self.closeVisible = paywall.design.close.show && paywall.design.close.delaySeconds <= 0
        self.selectedID = Self.initialSelection(design: paywall.design, packages: packages)
    }

    /// A paywall sells win-back offers only when its design says so: otherwise every plan reads,
    /// and is bought, as if it had none — the design and the paywall are as they always were.
    static func applyingWinBack(_ packages: [PaywallPackage], design: PaywallDesign) -> [PaywallPackage] {
        guard !design.behavior.winBackOffers else { return packages }
        return packages.map { p in
            var p = p
            p.product.isEligibleForWinBack = false
            return p
        }
    }

    /// The design's pre-selected plan when it is on offer, otherwise the first plan the paywall shows.
    static func initialSelection(design: PaywallDesign, packages: [PaywallPackage]) -> String? {
        let ids = packages.map(\.id)
        if let pre = design.behavior.selectedPackage, ids.contains(pre) { return pre }
        for b in design.content + design.footer {
            if case .plans(let p) = b.kind, let first = (p.packages ?? ids).first(where: ids.contains) { return first }
            if case .trialToggle(let t) = b.kind, ids.contains(t.onPackage) { return t.onPackage }
        }
        return ids.first
    }

    // MARK: Packages

    func package(_ id: String?) -> PaywallPackage? { id.flatMap { id in packages.first { $0.id == id } } }
    var selected: PaywallPackage? { package(selectedID) }

    /// The plans a Plans block shows, in its order, skipping any StoreKit didn't return.
    func plans(_ block: PaywallBlock.Plans) -> [PaywallPackage] {
        guard let order = block.packages else { return packages }
        return order.compactMap { package($0) }
    }

    /// The app's colours (`paywallColors`), applied while the container's body is drawn: not
    /// published, so no redraw loop, and every block reads them on the same pass. A later change
    /// (rare: the app's theme changing under an open paywall) redraws once.
    func applyColors(_ colors: [String: Color]) {
        defer { appliedColors = true }
        guard colors != theme.overrides else { return }
        theme.overrides = colors
        if appliedColors { DispatchQueue.main.async { [weak self] in self?.objectWillChange.send() } }
    }
    private var appliedColors = false

    func select(_ id: String) {
        guard id != selectedID, package(id) != nil else { return }
        selectedID = id
        handlers.planSelected?(id)
        if design.behavior.haptics { Haptics.selection() }
        if live, Horse.isConfigured, let p = package(id) {
            Horse.shared.paywallPlanSelected(offering: paywall.offeringId, productId: p.product.id, placement: placement)
        }
    }

    // MARK: Words

    /// The first Plans block, whose labels say what each plan compares with.
    private var plansBlock: PaywallBlock.Plans? {
        for b in design.content + design.footer { if case .plans(let p) = b.kind { return p } }
        return nil
    }

    /// What `{{variables}}` describe for `packageId` (the selected plan when nil).
    func context(for packageId: String?, countdown: String? = nil) -> PaywallTextContext {
        let p = package(packageId ?? selectedID)
        let compareAt = p.flatMap { plansBlock?.labels(for: $0.id).compareAt }
        let shown = plansBlock.map(plans) ?? packages
        return PaywallTextContext(
            product: p?.product,
            originalPrice: p.flatMap { PaywallPricing.originalPrice($0.product, compareAt: compareAt, other: package(compareAt?.packageId)?.product) },
            dearestPerWeek: PaywallPricing.dearestPerWeek(shown.map(\.product)),
            locale: locale,
            countdown: countdown
        )
    }

    /// The text for `key` with its variables filled in; "" when the design has none.
    func text(_ key: String?, about packageId: String? = nil, countdown: String? = nil) -> String {
        guard let key, let template = design.strings[key] else { return "" }
        return PaywallTemplate.render(template, context(for: packageId, countdown: countdown))
    }

    func text(_ variants: PaywallBlock.Variants?) -> String {
        guard let variants else { return "" }
        return text(PaywallTemplate.variant(variants, for: selected?.product))
    }

    func shows(_ block: PaywallBlock) -> Bool {
        PaywallTemplate.shows(block.showIf, for: selected?.product) && PaywallTemplate.shows(placements: block.placements, current: placement)
    }

    // MARK: Actions

    /// Runs `action`, behind the grown-up check when the design asks for one.
    func perform(_ action: GatedAction) {
        if design.behavior.parentalGate { gate = action } else { run(action) }
    }

    func run(_ action: GatedAction) {
        gate = nil
        switch action {
        case .purchase: Task { await purchase() }
        case .restore: Task { await restore() }
        case .open(let url): openURL(url)
        case .manage:
            #if os(iOS) && !targetEnvironment(macCatalyst)
            showManage = true
            #else
            openURL(LegalActions.manageURL)
            #endif
        case .redeem: showRedeem = true
        }
    }

    func revealClose(after seconds: Double) async {
        guard design.close.show, !closeVisible else { return }
        try? await Task.sleep(nanoseconds: UInt64(max(0, seconds) * 1_000_000_000))
        withAnimation(.easeIn(duration: 0.4)) { closeVisible = true }
    }

    private func purchase() async {
        guard busy == nil, let p = selected else { return }
        busy = .purchasing
        defer { busy = nil }
        guard live, let package = p.package else {
            // A preview buys nothing: show what success looks like.
            try? await Task.sleep(nanoseconds: 600_000_000)
            await succeed(nil, package: p)
            return
        }
        do {
            // With the win-back offer the plan was worded with, if it has one; otherwise as ever.
            let result: PurchaseResult
            if let offer = p.product.redeemableWinBack {
                result = try await Horse.shared.purchase(package: package, winBackOffer: offer)
            } else {
                result = try await Horse.shared.purchase(package: package)
            }
            if result.userCancelled { return }
            await succeed(result.customerInfo, package: p)
        } catch HorseError.purchaseCancelled {
            return
        } catch HorseError.purchasePending {
            alert = Alert(title: "", message: messages.pending)
        } catch {
            alert = Alert(title: messages.errorTitle, message: error.localizedDescription)
            handlers.purchaseFailed?(error)
        }
    }

    private func succeed(_ info: CustomerInfo?, package: PaywallPackage) async {
        if design.behavior.haptics { Haptics.success() }
        if let info { reportPurchase(info, package: package) }
        if design.behavior.confettiOnSuccess, !reduceMotion {
            celebrating = true
            try? await Task.sleep(nanoseconds: 1_600_000_000)
        }
        if design.behavior.dismissOnPurchase { onFinish() }
    }

    /// Tells the app: the plain handler, and the one that wants to know what was bought.
    func reportPurchase(_ info: CustomerInfo, package p: PaywallPackage) {
        handlers.purchaseCompleted?(info)
        handlers.purchased?(PaywallPurchase(customerInfo: info, packageId: p.id, product: p.product, placement: placement))
    }

    private func restore() async {
        guard busy == nil else { return }
        busy = .restoring
        defer { busy = nil }
        guard live, Horse.isConfigured else {
            try? await Task.sleep(nanoseconds: 600_000_000)
            alert = Alert(title: "", message: messages.nothingToRestore)
            return
        }
        do {
            let info = try await Horse.shared.restorePurchases()
            handlers.restoreCompleted?(info)
            if info.entitlements.active.isEmpty {
                alert = Alert(title: "", message: messages.nothingToRestore)
            } else if design.behavior.dismissOnPurchase {
                onFinish()
            } else {
                alert = Alert(title: "", message: messages.restored)
            }
        } catch {
            alert = Alert(title: messages.errorTitle, message: error.localizedDescription)
            handlers.purchaseFailed?(error)
        }
    }
}

/// Taps the user can feel, where the device has a Taptic Engine.
enum Haptics {
    @MainActor static func selection() {
        #if os(iOS)
        UISelectionFeedbackGenerator().selectionChanged()
        #endif
    }
    @MainActor static func success() {
        #if os(iOS)
        UINotificationFeedbackGenerator().notificationOccurred(.success)
        #endif
    }
}
