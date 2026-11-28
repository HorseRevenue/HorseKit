import Foundation
import StoreKit

/// Offline fallback: derive entitlements from StoreKit's own verified view of the device
/// (`Transaction.currentEntitlements`) using the product→entitlement map cached from the
/// server. Used when the server is unreachable, and merged with server data so a device
/// never loses access because our backend is down.
enum LocalEntitlements {
    struct Snapshot {
        var entitlements: [String: EntitlementInfo] = [:]
        var activeSubscriptions: Set<String> = []
        var purchased: Set<String> = []
        var jws: [String] = []
        var unfinished: [Transaction] = []
    }

    static func snapshot(config: ConfigResponse?) async -> Snapshot {
        var snap = Snapshot()
        let now = Date()
        for await result in Transaction.currentEntitlements {
            guard case .verified(let tx) = result else { continue }
            snap.jws.append(result.jwsRepresentation)
            snap.purchased.insert(tx.productID)
            if tx.revocationDate != nil { continue }
            let isSub = tx.productType == .autoRenewable
            if isSub { snap.activeSubscriptions.insert(tx.productID) }
            guard let cfg = config, let product = cfg.products[tx.productID] else { continue }
            let sandbox = isSandbox(tx)
            if sandbox && !cfg.policies.sandboxGrantsEntitlements { continue }
            var expires = tx.expirationDate
            if product.type == "non_renewing", let days = product.nonRenewingDurationDays {
                expires = tx.purchaseDate.addingTimeInterval(TimeInterval(days) * 86_400)
            }
            if product.type == "consumable" { continue }
            if let e = expires, e < now { continue }
            let period: PeriodType = periodType(tx)
            for entId in product.entitlementIds {
                let info = EntitlementInfo(identifier: entId, isActive: true, willRenew: isSub, periodType: period, latestPurchaseDate: tx.purchaseDate, originalPurchaseDate: tx.originalPurchaseDate, expirationDate: expires, store: .appStore, productIdentifier: tx.productID, isSandbox: sandbox, ownershipType: tx.ownershipType == .familyShared ? .familyShared : .purchased)
                if let existing = snap.entitlements[entId] {
                    // Keep the one that lasts longer (nil = lifetime).
                    let keepExisting: Bool
                    switch (existing.expirationDate, info.expirationDate) {
                    case (nil, _): keepExisting = true
                    case (_, nil): keepExisting = false
                    case (let a?, let b?): keepExisting = a >= b
                    }
                    if keepExisting { continue }
                }
                snap.entitlements[entId] = info
            }
        }
        for await result in Transaction.unfinished {
            if case .verified(let tx) = result { snap.unfinished.append(tx) }
        }
        return snap
    }

    static func isSandbox(_ tx: Transaction) -> Bool {
        if #available(iOS 16.0, macOS 13.0, tvOS 16.0, watchOS 9.0, *) {
            return tx.environment != .production
        }
        return false
    }

    static func periodType(_ tx: Transaction) -> PeriodType {
        if #available(iOS 17.2, macOS 14.2, tvOS 17.2, watchOS 10.2, visionOS 1.1, *) {
            switch tx.offer?.type {
            case .introductory?:
                if #available(iOS 18.0, macOS 15.0, tvOS 18.0, watchOS 11.0, visionOS 2.0, *) {
                    return tx.offer?.paymentMode == .freeTrial ? .trial : .intro
                }
                return .trial
            // As the server files them: promotional offers, offer codes and win-backs are `promo`.
            case .promotional?, .code?, .winBack?: return .promo
            default: return .normal
            }
        }
        if #available(iOS 16.0, macOS 13.0, tvOS 16.0, watchOS 9.0, *) {
            // Best effort on older OSes.
            return .normal
        }
        return .normal
    }

    /// Merge server info with the local snapshot: union of active entitlements (local wins only
    /// when the server has nothing active for that entitlement).
    static func merge(server: CustomerInfo, local: Snapshot) -> CustomerInfo {
        var all = server.entitlements.all
        var active = server.entitlements.active
        // A blocked entitlement must not come back through the on-device fallback — the
        // server deliberately took it away (support/testing) while the purchase still exists.
        let blocksAll = server.blockedEntitlements.contains("*")
        for (id, info) in local.entitlements where active[id] == nil {
            if blocksAll || server.blockedEntitlements.contains(id) { continue }
            all[id] = info
            active[id] = info
        }
        return CustomerInfo(
            originalAppUserId: server.originalAppUserId,
            requestDate: server.requestDate,
            firstSeen: server.firstSeen,
            entitlements: EntitlementInfos(all: all, active: active),
            activeSubscriptions: server.activeSubscriptions.union(local.activeSubscriptions),
            allPurchasedProductIdentifiers: server.allPurchasedProductIdentifiers.union(local.purchased),
            latestExpirationDate: server.latestExpirationDate,
            subscriptions: server.subscriptions,
            nonSubscriptions: server.nonSubscriptions,
            managementURL: server.managementURL,
            appAccountToken: server.appAccountToken,
            blockedEntitlements: server.blockedEntitlements,
            isFromServer: server.isFromServer
        )
    }

    /// A CustomerInfo built purely on-device (first launch offline).
    static func standalone(appUserID: String, local: Snapshot, appAccountToken: String) -> CustomerInfo {
        CustomerInfo(
            originalAppUserId: appUserID,
            requestDate: Date(),
            firstSeen: Date(),
            entitlements: EntitlementInfos(all: local.entitlements, active: local.entitlements),
            activeSubscriptions: local.activeSubscriptions,
            allPurchasedProductIdentifiers: local.purchased,
            latestExpirationDate: local.entitlements.values.compactMap(\.expirationDate).max(),
            subscriptions: [:],
            nonSubscriptions: [],
            managementURL: URL(string: "https://apps.apple.com/account/subscriptions"),
            appAccountToken: appAccountToken,
            isFromServer: false
        )
    }
}
