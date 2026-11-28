import SwiftUI
import StoreKit
@_spi(HorseKitUI) import HorseKitCore

/// The paywall designed for an offering in the Horse Revenue dashboard, drawn natively.
///
/// ```swift
/// .fullScreenCover(isPresented: $showPaywall) {
///     PaywallView(placement: "onboarding")
///         .onPurchaseCompleted { _ in unlock() }
///         .paywallComponent("mascot") { _ in MascotView() }
/// }
/// ```
///
/// It loads the offering and its design (instantly from the cache when it has been seen), checks
/// the user's intro-offer eligibility before saying "free trial" — and, when the design sells
/// win-back offers, which one this Apple ID can redeem (iOS 18) — buys through
/// `Horse.shared.purchase(package:)` (with the win-back offer when the plan shows one), and
/// reports shown / plan selected / closed with no app code.
/// With no design for the offering — or offline with nothing cached — it shows `fallback`: the
/// app's own paywall, ideally.
public struct PaywallView: View {
    enum Source {
        case current
        case placement(String)
        case offering(Offering)
        case offeringID(String)
        case design(Paywall, [PaywallPackage])
    }

    private let source: Source
    private let placement: String?
    private let draft: Bool
    private let fallback: AnyView?
    @StateObject private var loader = PaywallLoader()

    /// The current offering's paywall (`offerings().current`).
    public init(draft: Bool = false) {
        self.init(source: .current, placement: nil, draft: draft, fallback: nil)
    }

    /// The paywall of the offering a placement names (falling back to the current one). Blocks the
    /// dashboard limited to some placements show only when it is one of them.
    public init(placement: String, draft: Bool = false) {
        self.init(source: .placement(placement), placement: placement, draft: draft, fallback: nil)
    }

    /// The paywall of this offering, opened from `placement` if you say where.
    public init(offering: Offering, placement: String? = nil, draft: Bool = false) {
        self.init(source: .offering(offering), placement: placement, draft: draft, fallback: nil)
    }

    /// The paywall of the offering with this id. An empty id is the placement's offering (or the
    /// current one), so an app can hand its own "which offering" setting straight through.
    public init(offeringIdentifier: String, placement: String? = nil, draft: Bool = false) {
        self.init(source: Self.source(offeringIdentifier, placement), placement: placement, draft: draft, fallback: nil)
    }

    /// The same, with the view to show when there is no design to draw (the app's own paywall).
    public init<Fallback: View>(offeringIdentifier: String, placement: String? = nil, draft: Bool = false, @ViewBuilder fallback: () -> Fallback) {
        self.init(source: Self.source(offeringIdentifier, placement), placement: placement, draft: draft, fallback: AnyView(fallback()))
    }

    static func source(_ offeringIdentifier: String, _ placement: String?) -> Source {
        if !offeringIdentifier.isEmpty { return .offeringID(offeringIdentifier) }
        return placement.map(Source.placement) ?? .current
    }

    /// The same, with the view to show when there is no design to draw (none published, or
    /// offline and never seen).
    public init<Fallback: View>(placement: String, draft: Bool = false, @ViewBuilder fallback: () -> Fallback) {
        self.init(source: .placement(placement), placement: placement, draft: draft, fallback: AnyView(fallback()))
    }
    public init<Fallback: View>(offering: Offering? = nil, placement: String? = nil, draft: Bool = false, @ViewBuilder fallback: () -> Fallback) {
        self.init(source: offering.map(Source.offering) ?? .current, placement: placement, draft: draft, fallback: AnyView(fallback()))
    }

    /// Draws `design` with `packages` and buys nothing — for SwiftUI previews, design reviews and
    /// tests. `design` is the SDK's (or the dashboard's) JSON decoded as `PaywallDesign`. A
    /// package's product can carry an intro offer and a win-back offer (`PaywallProductInfo.winBack`,
    /// `isEligibleForWinBack`) to preview what an eligible customer sees; a win-back shows only
    /// when the design sells them (`behavior.winBackOffers`), as on a device.
    public init(design: PaywallDesign, packages: [PaywallPackage], offeringIdentifier: String = "preview", locale: String = "en", placement: String? = nil) {
        self.init(source: .design(Paywall(offeringId: offeringIdentifier, locale: locale, design: design), packages), placement: placement, draft: false, fallback: nil)
    }

    private init(source: Source, placement: String?, draft: Bool, fallback: AnyView?) {
        self.source = source; self.placement = placement; self.draft = draft; self.fallback = fallback
    }

    public var body: some View {
        Group {
            switch loader.state {
            case .loading:
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            case .ready(let model):
                PaywallContainer(model: model, loader: loader).id(model.paywall.offeringId)
            case .failed(let error):
                if let fallback { fallback } else { PaywallUnavailable(error: error) { Task { await loader.load(source, placement: placement, draft: draft) } } }
            }
        }
        .task { if case .loading = loader.state { await loader.load(source, placement: placement, draft: draft) } }
    }
}

/// Gets a paywall from nothing to drawable: offering, design, products, eligibility.
@MainActor
final class PaywallLoader: ObservableObject {
    enum State { case loading, ready(PaywallModel), failed(Error) }
    @Published private(set) var state: State = .loading
    private var offerings: Offerings?
    private var placement: String?
    private var draft = false

    func load(_ source: PaywallView.Source, placement: String?, draft: Bool) async {
        self.placement = placement
        self.draft = draft
        if case .design(let paywall, let packages) = source {
            state = .ready(PaywallModel(paywall: paywall, packages: packages, placement: placement, live: false))
            return
        }
        do {
            guard Horse.isConfigured else { throw HorseError.notConfigured }
            let offering: Offering
            switch source {
            case .offering(let o): offering = o
            default:
                let all = try await Horse.shared.offerings()
                offerings = all
                switch source {
                case .placement(let p): guard let o = all.currentOffering(forPlacement: p) else { throw PaywallError.noOffering }; offering = o
                case .offeringID(let id): guard let o = all.offering(identifier: id) else { throw PaywallError.noOffering }; offering = o
                default: guard let o = all.current else { throw PaywallError.noOffering }; offering = o
                }
            }
            state = .ready(try await model(for: offering))
        } catch {
            PaywallLog.warn("paywall: \(error.localizedDescription)")
            state = .failed(error)
        }
    }

    /// `behavior.nextPaywall`: the next offering's paywall in place of this one.
    func open(offeringId: String) async -> Bool {
        do {
            let all: Offerings
            if let o = offerings { all = o } else { all = try await Horse.shared.offerings(); offerings = all }
            guard let next = all.offering(identifier: offeringId) else { return false }
            state = .ready(try await model(for: next))
            return true
        } catch {
            PaywallLog.warn("next paywall \(offeringId): \(error.localizedDescription)")
            return false
        }
    }

    private func model(for offering: Offering) async throws -> PaywallModel {
        let paywall = try await Horse.shared.paywall(for: offering, draft: draft)
        let locale = Locale(identifier: paywall.locale)
        // Win-back offers only for a design that sells them, and only those this Apple ID can
        // redeem now (none below iOS 18).
        let winBacks = paywall.design.behavior.winBackOffers ? await Horse.shared.eligibleWinBackOffers(for: offering.availablePackages.map(\.storeProduct)) : [:]
        var packages: [PaywallPackage] = []
        for p in offering.availablePackages {
            // Before any trial wording: a trial is per Apple ID per subscription group, and used up.
            let eligible = await p.storeProduct.subscription?.isEligibleForIntroOffer ?? false
            packages.append(PaywallPackage(package: p, product: PaywallProductInfo(product: p.storeProduct, textLocale: locale, isEligibleForIntro: eligible, winBack: winBacks[p.storeProduct.id])))
        }
        // Fully drawn on the first frame when the prefetch hasn't run (a placement's offering).
        await PaywallAssetCache.shared.prefetch(Array(paywall.design.assetURLs.filter { $0.pathExtension.lowercased() != "mp4" && $0.pathExtension.lowercased() != "mov" }.prefix(6)))
        return PaywallModel(paywall: paywall, packages: packages, placement: placement, live: true)
    }
}

/// Wires a model to its surroundings: the app's handlers, dismissing, opening links, the
/// next-paywall swap, and the shown / closed reports.
private struct PaywallContainer: View {
    @ObservedObject var model: PaywallModel
    let loader: PaywallLoader
    @Environment(\.paywallHandlers) private var handlers
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @Environment(\.paywallColors) private var colors

    var body: some View {
        // Before the screen is drawn, so its first frame already wears the app's colours.
        let _ = model.applyColors(colors)
        PaywallScreen(model: model)
            .onAppear {
                model.handlers = handlers
                model.openURL = { openURL($0) }
                model.onFinish = finish
                model.onClose = close
                if model.live, Horse.isConfigured { Horse.shared.paywallShown(offering: model.paywall.offeringId, placement: model.placement) }
            }
            .onDisappear {
                if model.live, Horse.isConfigured { Horse.shared.paywallClosed(offering: model.paywall.offeringId, placement: model.placement) }
            }
    }

    private func finish() {
        handlers.dismiss?()
        dismiss()
    }

    private func close() {
        let next = model.design.behavior.nextPaywall
        guard model.memory.recordClose(model.paywall.offeringId, next: next), let next, model.live else { return finish() }
        Task { if !(await loader.open(offeringId: next.offeringId)) { finish() } }
    }
}

/// When there is no design to draw and the app gave no fallback.
private struct PaywallUnavailable: View {
    let error: Error
    let retry: () -> Void
    @Environment(\.dismiss) private var dismiss
    @Environment(\.paywallHandlers) private var handlers

    var body: some View {
        let m = PaywallMessages.forLocale(Locale.preferredLanguages.first ?? "en")
        VStack(spacing: 14) {
            Text(m.unavailable).font(.headline).multilineTextAlignment(.center)
            HStack(spacing: 12) {
                Button(m.retry, action: retry)
                Button(m.close) { handlers.dismiss?(); dismiss() }
            }
        }
        .padding(30)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
