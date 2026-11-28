import Foundation
import StoreKit

// MARK: - Win-back offers
//
// Apple's win-back offers (iOS 18) bring back a subscriber who left: a lower price, or some time
// free, that only someone App Store Connect's rules admit can take — how long they paid, how long
// ago they left. StoreKit says, per subscription group, which offers this Apple ID can redeem now
// (`RenewalInfo.eligibleWinBackOfferIDs`, best first). An offer the App Store doesn't promote
// reaches nobody unless the app sells it, which is what this is for.

extension Horse {
    /// The win-back offer this Apple ID can redeem now on each of `products`, by product id:
    /// Apple's best for them where a product has several. Products without one, a customer who
    /// isn't eligible, and any OS before iOS 18 / macOS 15 / tvOS 18 / watchOS 11 / visionOS 2
    /// get nothing, so a paywall built on this reads and sells exactly as before for them.
    ///
    /// Reads StoreKit's own records (`Product.SubscriptionInfo.status(for:)`), one request per
    /// subscription group; never throws — a StoreKit failure is logged and means none.
    public func eligibleWinBackOffers(for products: [Product]) async -> [String: PaywallWinBackOffer] {
        guard #available(iOS 18.0, macOS 15.0, tvOS 18.0, watchOS 11.0, visionOS 2.0, *) else { return [:] }
        var eligibleByGroup: [String: [String]] = [:]
        var out: [String: PaywallWinBackOffer] = [:]
        for product in products {
            guard let sub = product.subscription, !sub.winBackOffers.isEmpty else { continue }
            let group = sub.subscriptionGroupID
            let eligible: [String]
            if let known = eligibleByGroup[group] {
                eligible = known
            } else {
                eligible = await Self.eligibleWinBackOfferIDs(group: group)
                eligibleByGroup[group] = eligible
            }
            if let offer = WinBackEligibility.best(sub.winBackOffers, id: \.id, eligible: eligible).flatMap({ PaywallWinBackOffer($0) }) {
                out[product.id] = offer
            }
        }
        return out
    }

    /// `eligibleWinBackOffers(for:)` for one package's product.
    public func eligibleWinBackOffer(for package: Package) async -> PaywallWinBackOffer? {
        await eligibleWinBackOffers(for: [package.storeProduct])[package.storeProduct.id]
    }

    /// Buys `package` with a win-back offer (one `eligibleWinBackOffer(for:)` returned): the
    /// customer's appAccountToken is attached and the purchase is credited to the offering's
    /// paywall, as `purchase(package:)` does.
    ///
    /// Throws `HorseError.storeKit` when the OS has no win-back offers or the product has no offer
    /// with that id — rather than buying at a price the customer wasn't shown. StoreKit itself
    /// refuses the purchase if the Apple ID is no longer eligible.
    public func purchase(package: Package, winBackOffer: PaywallWinBackOffer) async throws -> PurchaseResult {
        let option = try Self.winBackPurchaseOption(winBackOffer, product: package.storeProduct)
        return try await purchase(product: package.storeProduct, options: [option], paywall: paywalls.context(forPackageFrom: package.offeringIdentifier), winBackOfferID: winBackOffer.id)
    }

    static func winBackPurchaseOption(_ offer: PaywallWinBackOffer, product: Product) throws -> Product.PurchaseOption {
        guard #available(iOS 18.0, macOS 15.0, tvOS 18.0, watchOS 11.0, visionOS 2.0, *) else {
            throw HorseError.storeKit(underlying: "win-back offers need iOS 18, macOS 15, tvOS 18, watchOS 11 or visionOS 2")
        }
        guard let storeOffer = product.subscription?.winBackOffers.first(where: { $0.id == offer.id }) else {
            throw HorseError.storeKit(underlying: "\(product.id) has no win-back offer \(offer.id)")
        }
        return .winBackOffer(storeOffer)
    }

    /// What StoreKit says this Apple ID can redeem in `group`, best first; [] when it can't say.
    @available(iOS 18.0, macOS 15.0, tvOS 18.0, watchOS 11.0, visionOS 2.0, *)
    private static func eligibleWinBackOfferIDs(group: String) async -> [String] {
        do {
            let statuses = try await Product.SubscriptionInfo.status(for: group)
            // Unverified renewal info is not trusted with a price.
            return WinBackEligibility.merged(statuses.compactMap { status -> [String]? in
                guard case .verified(let info) = status.renewalInfo else { return nil }
                return info.eligibleWinBackOfferIDs
            })
        } catch {
            HorseLog.warn("win-back eligibility for group \(group): \(error.localizedDescription)")
            return []
        }
    }
}

/// The rules, pure so they are tested without StoreKit.
enum WinBackEligibility {
    /// The ids from every status of a group (Family Sharing can give more than one), each once, in
    /// the order they first appear: Apple sorts each list best first.
    static func merged(_ lists: [[String]]) -> [String] {
        var seen = Set<String>()
        return lists.flatMap { $0 }.filter { seen.insert($0).inserted }
    }

    /// The best of a product's offers this customer can redeem: the earliest of `eligible` (Apple's
    /// order) that the product has. An offer StoreKit gave no id can't be matched, so never wins.
    static func best<Offer>(_ offers: [Offer], id: (Offer) -> String?, eligible: [String]) -> Offer? {
        for wanted in eligible {
            if let match = offers.first(where: { id($0) == wanted }) { return match }
        }
        return nil
    }

    /// The analytics properties of a purchase: the product, and the win-back offer when one is used.
    static func purchaseProps(productID: String, winBackOfferID: String?) -> [String: Any] {
        var props: [String: Any] = ["product_id": productID]
        if let winBackOfferID {
            props["offer_type"] = "win_back"
            props["offer_id"] = winBackOfferID
        }
        return props
    }
}
