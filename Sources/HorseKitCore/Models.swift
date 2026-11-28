import Foundation
import StoreKit

// MARK: - Customer info (mirrors the server's CustomerInfo JSON; dates are epoch ms on the wire)

/// What the customer pays right now: the list price (`normal`), an introductory free trial, a paid
/// introductory price, or `promo` — a promotional offer, an offer code or a win-back offer.
public enum PeriodType: String, Codable, Sendable {
    case trial, intro, normal, promo

    /// A value this SDK doesn't know reads as `normal`: one new word from the server must never
    /// make a whole `CustomerInfo` undecodable (the server's `promo` did that to 1.7 and older).
    public init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = PeriodType(rawValue: raw) ?? .normal
    }
}
public enum OwnershipType: String, Codable, Sendable { case purchased = "PURCHASED", familyShared = "FAMILY_SHARED" }
/// Where a purchase was made. A customer of an app on both stores can hold either, and the iPhone
/// sees what was bought on Android too (the same entitlements).
public enum Store: String, Codable, Sendable {
    case appStore = "app_store", playStore = "play_store", promotional

    /// A store this SDK doesn't know reads as the App Store, for the same reason as `PeriodType`.
    public init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = Store(rawValue: raw) ?? .appStore
    }
}
/// `paused` is Google Play's: the subscriber put it on hold, and it grants nothing until it resumes.
public enum SubscriptionStatus: String, Codable, Sendable {
    case active, expired, billingRetry = "billing_retry", gracePeriod = "grace_period", revoked, paused

    /// A status this SDK doesn't know reads as expired: it grants nothing it can't explain.
    public init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = SubscriptionStatus(rawValue: raw) ?? .expired
    }
}

public struct EntitlementInfo: Codable, Sendable, Equatable {
    public let identifier: String
    public let isActive: Bool
    public let willRenew: Bool
    public let periodType: PeriodType
    public let latestPurchaseDate: Date
    public let originalPurchaseDate: Date
    public let expirationDate: Date?
    public let store: Store
    public let productIdentifier: String
    public let isSandbox: Bool
    public let unsubscribeDetectedAt: Date?
    public let billingIssueDetectedAt: Date?
    public let ownershipType: OwnershipType

    public init(identifier: String, isActive: Bool, willRenew: Bool, periodType: PeriodType, latestPurchaseDate: Date, originalPurchaseDate: Date, expirationDate: Date?, store: Store, productIdentifier: String, isSandbox: Bool, unsubscribeDetectedAt: Date? = nil, billingIssueDetectedAt: Date? = nil, ownershipType: OwnershipType = .purchased) {
        self.identifier = identifier; self.isActive = isActive; self.willRenew = willRenew; self.periodType = periodType
        self.latestPurchaseDate = latestPurchaseDate; self.originalPurchaseDate = originalPurchaseDate; self.expirationDate = expirationDate
        self.store = store; self.productIdentifier = productIdentifier; self.isSandbox = isSandbox
        self.unsubscribeDetectedAt = unsubscribeDetectedAt; self.billingIssueDetectedAt = billingIssueDetectedAt; self.ownershipType = ownershipType
    }
}

public struct EntitlementInfos: Codable, Sendable, Equatable {
    public let all: [String: EntitlementInfo]
    public let active: [String: EntitlementInfo]
    public subscript(_ id: String) -> EntitlementInfo? { all[id] }
    public init(all: [String: EntitlementInfo], active: [String: EntitlementInfo]) { self.all = all; self.active = active }
}

public struct SubscriptionInfo: Codable, Sendable, Equatable {
    public struct Price: Codable, Sendable, Equatable { public let amount: Double; public let currency: String }
    public let productIdentifier: String
    public let originalTransactionId: String
    public let status: SubscriptionStatus
    public let isActive: Bool
    public let willRenew: Bool
    public let periodType: PeriodType
    public let purchaseDate: Date
    public let originalPurchaseDate: Date
    public let expiresDate: Date?
    public let gracePeriodExpiresDate: Date?
    public let unsubscribeDetectedAt: Date?
    public let billingIssuesDetectedAt: Date?
    public let refundedAt: Date?
    public let isSandbox: Bool
    public let ownershipType: OwnershipType
    public let storefront: String?
    public let price: Price?
    /// Absent from servers before Google Play, and from caches written by older versions.
    private let storeValue: Store?
    /// Where it was bought.
    public var store: Store { storeValue ?? .appStore }

    enum CodingKeys: String, CodingKey {
        case productIdentifier, originalTransactionId, status, isActive, willRenew, periodType, purchaseDate, originalPurchaseDate, expiresDate, gracePeriodExpiresDate, unsubscribeDetectedAt, billingIssuesDetectedAt, refundedAt, isSandbox, ownershipType, storefront, price
        case storeValue = "store"
    }
}

public struct NonSubscriptionTransaction: Codable, Sendable, Equatable {
    public let transactionIdentifier: String
    public let productIdentifier: String
    public let purchaseDate: Date
    public let isSandbox: Bool
    public let revokedAt: Date?
}

public struct CustomerInfo: Codable, Sendable, Equatable {
    public let originalAppUserId: String
    public let requestDate: Date
    public let firstSeen: Date
    public let entitlements: EntitlementInfos
    public let activeSubscriptions: Set<String>
    public let allPurchasedProductIdentifiers: Set<String>
    public let latestExpirationDate: Date?
    public let subscriptions: [String: SubscriptionInfo]
    public let nonSubscriptions: [NonSubscriptionTransaction]
    public let managementURL: URL?
    public let appAccountToken: String
    /// Entitlements an admin is blocking for this customer (support/testing). "*" = all.
    /// The purchase is still on file; it just doesn't grant while the block is in place —
    /// so the SDK must not re-grant it from StoreKit either.
    public let blockedEntitlements: [String]
    /// False when this info was assembled on-device from StoreKit (server unreachable).
    public var isFromServer: Bool = true

    enum CodingKeys: String, CodingKey {
        case originalAppUserId, requestDate, firstSeen, entitlements, activeSubscriptions, allPurchasedProductIdentifiers, latestExpirationDate, subscriptions, nonSubscriptions, managementURL, appAccountToken, blockedEntitlements, isFromServer
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        originalAppUserId = try c.decode(String.self, forKey: .originalAppUserId)
        requestDate = try c.decode(Date.self, forKey: .requestDate)
        firstSeen = try c.decode(Date.self, forKey: .firstSeen)
        entitlements = try c.decode(EntitlementInfos.self, forKey: .entitlements)
        activeSubscriptions = Set(try c.decodeIfPresent([String].self, forKey: .activeSubscriptions) ?? [])
        allPurchasedProductIdentifiers = Set(try c.decodeIfPresent([String].self, forKey: .allPurchasedProductIdentifiers) ?? [])
        latestExpirationDate = try c.decodeIfPresent(Date.self, forKey: .latestExpirationDate)
        subscriptions = try c.decodeIfPresent([String: SubscriptionInfo].self, forKey: .subscriptions) ?? [:]
        nonSubscriptions = try c.decodeIfPresent([NonSubscriptionTransaction].self, forKey: .nonSubscriptions) ?? []
        managementURL = (try c.decodeIfPresent(String.self, forKey: .managementURL)).flatMap(URL.init(string:))
        appAccountToken = try c.decodeIfPresent(String.self, forKey: .appAccountToken) ?? ""
        blockedEntitlements = try c.decodeIfPresent([String].self, forKey: .blockedEntitlements) ?? []
        isFromServer = try c.decodeIfPresent(Bool.self, forKey: .isFromServer) ?? true
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(originalAppUserId, forKey: .originalAppUserId)
        try c.encode(requestDate, forKey: .requestDate)
        try c.encode(firstSeen, forKey: .firstSeen)
        try c.encode(entitlements, forKey: .entitlements)
        try c.encode(Array(activeSubscriptions), forKey: .activeSubscriptions)
        try c.encode(Array(allPurchasedProductIdentifiers), forKey: .allPurchasedProductIdentifiers)
        try c.encodeIfPresent(latestExpirationDate, forKey: .latestExpirationDate)
        try c.encode(subscriptions, forKey: .subscriptions)
        try c.encode(nonSubscriptions, forKey: .nonSubscriptions)
        try c.encodeIfPresent(managementURL?.absoluteString, forKey: .managementURL)
        try c.encode(appAccountToken, forKey: .appAccountToken)
        try c.encode(blockedEntitlements, forKey: .blockedEntitlements)
        try c.encode(isFromServer, forKey: .isFromServer)
    }

    init(originalAppUserId: String, requestDate: Date, firstSeen: Date, entitlements: EntitlementInfos, activeSubscriptions: Set<String>, allPurchasedProductIdentifiers: Set<String>, latestExpirationDate: Date?, subscriptions: [String: SubscriptionInfo], nonSubscriptions: [NonSubscriptionTransaction], managementURL: URL?, appAccountToken: String, blockedEntitlements: [String] = [], isFromServer: Bool) {
        self.originalAppUserId = originalAppUserId; self.requestDate = requestDate; self.firstSeen = firstSeen; self.entitlements = entitlements
        self.activeSubscriptions = activeSubscriptions; self.allPurchasedProductIdentifiers = allPurchasedProductIdentifiers; self.latestExpirationDate = latestExpirationDate
        self.subscriptions = subscriptions; self.nonSubscriptions = nonSubscriptions; self.managementURL = managementURL; self.appAccountToken = appAccountToken; self.blockedEntitlements = blockedEntitlements; self.isFromServer = isFromServer
    }

    /// Convenience: is this entitlement active right now (also re-checks expiration locally).
    public func isEntitled(_ identifier: String) -> Bool {
        if blockedEntitlements.contains("*") || blockedEntitlements.contains(identifier) { return false }
        guard let e = entitlements.active[identifier] else { return false }
        if let exp = e.expirationDate, exp < Date() { return false }
        return e.isActive
    }
}

// MARK: - Offerings

public enum PackageType: String, Codable, Sendable {
    case lifetime, annual, sixMonth = "six_month", threeMonth = "three_month", twoMonth = "two_month", monthly, weekly, custom
}

public struct Package: Identifiable, Sendable {
    public let identifier: String
    public let packageType: PackageType
    public let storeProduct: Product
    public let offeringIdentifier: String
    public var id: String { identifier }
    /// Convenience mirrors of RevenueCat's package helpers.
    public var localizedPriceString: String { storeProduct.displayPrice }
    public var productIdentifier: String { storeProduct.id }
}

public struct Offering: Identifiable, Sendable {
    public let identifier: String
    public let serverDescription: String
    public let metadata: [String: JSONValue]
    public let availablePackages: [Package]
    /// The version of the paywall designed for this offering in the dashboard (`PaywallView`); nil
    /// when it has none, or when the server is too old to say.
    public let paywallVersion: Int?
    /// False when the server said this offering has no paywall design; true when it has one, or
    /// didn't say (an older server), in which case asking is the only way to know.
    let mayHavePaywall: Bool
    public var id: String { identifier }
    /// The dashboard has a published paywall design for this offering.
    public var hasPaywall: Bool { paywallVersion != nil }

    public init(identifier: String, serverDescription: String, metadata: [String: JSONValue], availablePackages: [Package], paywallVersion: Int? = nil) {
        self.init(identifier: identifier, serverDescription: serverDescription, metadata: metadata, availablePackages: availablePackages, paywallVersion: paywallVersion, mayHavePaywall: true)
    }
    init(identifier: String, serverDescription: String, metadata: [String: JSONValue], availablePackages: [Package], paywallVersion: Int?, mayHavePaywall: Bool) {
        self.identifier = identifier; self.serverDescription = serverDescription; self.metadata = metadata
        self.availablePackages = availablePackages; self.paywallVersion = paywallVersion; self.mayHavePaywall = mayHavePaywall || paywallVersion != nil
    }

    public var lifetime: Package? { availablePackages.first { $0.packageType == .lifetime } }
    public var annual: Package? { availablePackages.first { $0.packageType == .annual } }
    public var sixMonth: Package? { availablePackages.first { $0.packageType == .sixMonth } }
    public var threeMonth: Package? { availablePackages.first { $0.packageType == .threeMonth } }
    public var twoMonth: Package? { availablePackages.first { $0.packageType == .twoMonth } }
    public var monthly: Package? { availablePackages.first { $0.packageType == .monthly } }
    public var weekly: Package? { availablePackages.first { $0.packageType == .weekly } }
    public func package(identifier: String) -> Package? { availablePackages.first { $0.identifier == identifier } }
    public func package(forProduct productId: String) -> Package? { availablePackages.first { $0.storeProduct.id == productId } }

    // MARK: Custom fields
    //
    // `metadata` is whatever the dashboard put on this offering (Offerings → Custom fields):
    // paywall copy, layout flags, close rules, anything. Typed accessors mirror RemoteConfig
    // so a missing or wrong-typed key falls back to your default instead of crashing.

    public func getMetadataValue<T>(for key: String, default defaultValue: T) -> T {
        (metadata[key]?.anyValue as? T) ?? defaultValue
    }
    public func string(_ key: String, default d: String = "") -> String {
        switch metadata[key] {
        case .string(let s)?: return s
        case .number(let n)?: return n == n.rounded() ? String(Int(n)) : String(n)
        case .bool(let b)?: return b ? "true" : "false"
        default: return d
        }
    }
    public func bool(_ key: String, default d: Bool = false) -> Bool {
        switch metadata[key] {
        case .bool(let b)?: return b
        case .string(let s)?: return ["true", "1", "yes"].contains(s.lowercased())
        case .number(let n)?: return n != 0
        default: return d
        }
    }
    public func number(_ key: String, default d: Double = 0) -> Double {
        switch metadata[key] {
        case .number(let n)?: return n
        case .string(let s)?: return Double(s) ?? d
        case .bool(let b)?: return b ? 1 : 0
        default: return d
        }
    }
    public func int(_ key: String, default d: Int = 0) -> Int { Int(number(key, default: Double(d))) }
    /// Nested objects/arrays as Foundation types.
    public func json(_ key: String) -> Any? { metadata[key]?.anyValue }
    /// Decode a nested object into your own `Decodable` (e.g. a paywall layout struct).
    public func decode<T: Decodable>(_ key: String, as type: T.Type) -> T? {
        guard let v = metadata[key], let data = try? JSONEncoder().encode(v) else { return nil }
        return try? JSONDecoder().decode(T.self, from: data)
    }
    /// The whole metadata dictionary decoded into your own type.
    public func decodeMetadata<T: Decodable>(as type: T.Type) -> T? {
        guard let data = try? JSONEncoder().encode(metadata) else { return nil }
        return try? JSONDecoder().decode(T.self, from: data)
    }
    public func hasMetadata(_ key: String) -> Bool { metadata[key] != nil }
}

public struct Offerings: Sendable {
    public let all: [String: Offering]
    public let current: Offering?
    public let placements: [String: String]
    public func offering(identifier: String) -> Offering? { all[identifier] }
    public subscript(_ identifier: String) -> Offering? { all[identifier] }
    /// Offering for a placement (e.g. "onboarding"), falling back to `current`.
    public func currentOffering(forPlacement placement: String) -> Offering? {
        if let id = placements[placement], let o = all[id] { return o }
        return current
    }
}

// MARK: - Purchases

public struct PurchaseResult: Sendable {
    public let customerInfo: CustomerInfo
    public let transaction: Transaction?
    public let userCancelled: Bool
    /// False if the server could not be reached; the transaction is queued and will be synced.
    public let syncedWithServer: Bool
}

public enum HorseError: Error, LocalizedError, Sendable {
    case notConfigured
    case network(underlying: String)
    case server(status: Int, code: String, message: String)
    case invalidResponse
    case productNotFound(String)
    case purchaseCancelled
    case purchasePending
    case storeKit(underlying: String)
    case verificationFailed

    public var errorDescription: String? {
        switch self {
        case .notConfigured: return "Horse is not configured. Call Horse.configure(apiKey:) at launch."
        case .network(let u): return "Network error: \(u)"
        case .server(let s, let c, let m): return "Server error \(s) (\(c)): \(m)"
        case .invalidResponse: return "Invalid server response"
        case .productNotFound(let id): return "Product \(id) not found in the App Store"
        case .purchaseCancelled: return "Purchase cancelled"
        case .purchasePending: return "Purchase is pending approval"
        case .storeKit(let u): return "StoreKit error: \(u)"
        case .verificationFailed: return "Transaction failed verification"
        }
    }
    public var isCancellation: Bool { if case .purchaseCancelled = self { return true } else { return false } }
}

// MARK: - JSON helper for offering metadata

// MARK: - Access codes

/// Access given by redeeming an access code (`Horse.redeem(code:token:)`): an entitlement for
/// a while, or for life, with no purchase. `CustomerInfo` shows it like any other entitlement,
/// with `store == .promotional`.
public struct CodeRedemption: Codable, Sendable, Equatable {
    /// The code as it was handed out, e.g. "7KQ4-XM9P-R2DW".
    public let code: String
    public let entitlementId: String
    /// When the access ends; nil = for life.
    public let expirationDate: Date?
    public let redeemedAt: Date
    /// This person's claim on the access. Keep it where a new install of the app finds it
    /// (iCloud's key-value store): `redeem(code:token:)` with it moves the access to that
    /// install without using the code again.
    public let token: String
    /// A new use of the code (false: this person's existing access, claimed again).
    public let isNew: Bool
    /// The access came over from another install.
    public let moved: Bool

    enum CodingKeys: String, CodingKey {
        case code, entitlementId, expirationDate = "expiresAt", redeemedAt, token, isNew = "created", moved
    }
}

/// Why a code couldn't be redeemed.
public enum RedeemCodeError: Error, LocalizedError, Sendable, Equatable {
    /// No such code.
    case invalid
    /// Switched off, or the access it gave was taken away.
    case disabled
    /// Past its last day, or the access it gave has ended.
    case expired
    /// Everyone it was for has redeemed it.
    case usedUp
    /// Not an access code but a discount code: the promo code of this offering.
    case discountCode(offeringId: String)
    /// Too many attempts from this device; try again in a minute.
    case rateLimited

    public var errorDescription: String? {
        switch self {
        case .invalid: return "No such code"
        case .disabled: return "This code is no longer valid"
        case .expired: return "This code has expired"
        case .usedUp: return "This code has already been used"
        case .discountCode(let id): return "This code opens the offering \(id)"
        case .rateLimited: return "Too many attempts; try again in a minute"
        }
    }
}

public enum JSONValue: Codable, Sendable, Equatable {
    case string(String), number(Double), bool(Bool), null, array([JSONValue]), object([String: JSONValue])

    public init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if c.decodeNil() { self = .null }
        else if let b = try? c.decode(Bool.self) { self = .bool(b) }
        else if let n = try? c.decode(Double.self) { self = .number(n) }
        else if let s = try? c.decode(String.self) { self = .string(s) }
        else if let a = try? c.decode([JSONValue].self) { self = .array(a) }
        else if let o = try? c.decode([String: JSONValue].self) { self = .object(o) }
        else { throw DecodingError.dataCorruptedError(in: c, debugDescription: "Unsupported JSON") }
    }
    public func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        switch self {
        case .string(let s): try c.encode(s)
        case .number(let n): try c.encode(n)
        case .bool(let b): try c.encode(b)
        case .null: try c.encodeNil()
        case .array(let a): try c.encode(a)
        case .object(let o): try c.encode(o)
        }
    }
    public var anyValue: Any {
        switch self {
        case .string(let s): return s
        case .number(let n): return n
        case .bool(let b): return b
        case .null: return NSNull()
        case .array(let a): return a.map(\.anyValue)
        case .object(let o): return o.mapValues(\.anyValue)
        }
    }
    public var stringValue: String? { if case .string(let s) = self { return s } else { return nil } }
    public var boolValue: Bool? { if case .bool(let b) = self { return b } else { return nil } }
    public var doubleValue: Double? { if case .number(let n) = self { return n } else { return nil } }
}

// MARK: - Wire types (internal)

struct CustomerInfoResponse: Decodable { let customerInfo: CustomerInfo }
struct SyncResponse: Decodable {
    struct Sync: Decodable { let applied: Int; let skipped: Int; let warnings: [String] }
    let customerInfo: CustomerInfo
    let sync: Sync?
}
struct OfferingsResponse: Decodable {
    struct PackageWire: Decodable { let identifier: String; let platformProductIdentifier: String; let packageType: String }
    struct OfferingWire: Decodable {
        struct PaywallRef: Decodable { let version: Int }
        let identifier: String; let description: String; let metadata: [String: JSONValue]; let packages: [PackageWire]
        /// `paywall: {version}` or null; absent on servers from before paywall designs.
        let paywall: PaywallRef?
        let saysPaywall: Bool
        enum CodingKeys: String, CodingKey { case identifier, description, metadata, packages, paywall }
        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            identifier = try c.decode(String.self, forKey: .identifier)
            description = try c.decode(String.self, forKey: .description)
            metadata = try c.decode([String: JSONValue].self, forKey: .metadata)
            packages = try c.decode([PackageWire].self, forKey: .packages)
            paywall = try? c.decodeIfPresent(PaywallRef.self, forKey: .paywall)
            saysPaywall = c.contains(.paywall)
        }
    }
    struct ProductWire: Decodable { let type: String; let entitlementIds: [String]; let period: String?; let nonRenewingDurationDays: Int? }
    let currentOfferingId: String?
    let offerings: [OfferingWire]
    let placements: [String: String]
    let products: [String: ProductWire]
}
struct ConfigResponse: Codable {
    struct ProductWire: Codable { let type: String; let entitlementIds: [String]; let nonRenewingDurationDays: Int? }
    struct Policies: Codable { let sandboxGrantsEntitlements: Bool }
    let appId: String
    let bundleId: String
    let entitlements: [String]
    let products: [String: ProductWire]
    let policies: Policies
}
struct ErrorResponse: Decodable {
    struct Inner: Decodable { let code: String; let message: String?; let details: [String: JSONValue]? }
    let error: Inner
}
struct RedeemResponse: Decodable { let customerInfo: CustomerInfo; let redemption: CodeRedemption }

/// The server's answer to an Apple Search Ads token.
struct SearchAdsTokenResponse: Decodable {
    let status: String

    /// Apple answered for this install (or already had): never send a token again. Anything else
    /// (`pending`, `invalid`, `expired`) means a later launch sends a fresh one — the server keeps
    /// asking Apple about a pending token on its own meanwhile.
    static func isFinal(_ status: String) -> Bool { ["attributed", "not_attributed", "sample", "already"].contains(status) }
}
