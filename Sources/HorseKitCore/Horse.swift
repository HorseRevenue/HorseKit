import Foundation
import StoreKit
#if canImport(UIKit)
import UIKit
#endif

/// Delegate for UIKit-style consumers; SwiftUI apps can observe `customerInfo` instead.
public protocol HorseDelegate: AnyObject {
    func horse(_ horse: Horse, didUpdate customerInfo: CustomerInfo)
}

/// The Horse Revenue SDK entry point — a RevenueCat-shaped facade over StoreKit 2 + the Horse Revenue API.
///
/// ```swift
/// Horse.configure(apiKey: "pk_…", appUserID: firebaseUid)      // at launch
/// let offerings = try await Horse.shared.offerings()
/// let result = try await Horse.shared.purchase(package: offerings.current!.monthly!)
/// if Horse.shared.customerInfo?.isEntitled("pro") == true { unlock() }
/// ```
@MainActor
public final class Horse: ObservableObject {
    // MARK: Configuration

    /// How previously-owned Apple purchases reach a customer. See `Configuration.restorePolicy`.
    public enum RestorePolicy: String, Sendable {
        case onRestore
        case automatic
    }

    /// Whether the SDK records product analytics at all.
    public enum Analytics: String, Sendable { case on, off }

    /// Where screen names come from.
    public enum ScreenTracking: String, Sendable {
        /// Only what the app reports: `.horseScreen("Paywall")` in SwiftUI, `Horse.shared.screen("…")` anywhere.
        case manual
        /// Also every UIViewController that appears, named after its class. UIKit only.
        case automatic
    }

    /// Whether the SDK reaches the network by itself, or only when the app asks.
    public enum StartPolicy: Sendable, Equatable {
        /// Fetch config, customer and remote config at `configure`, and again on every
        /// foreground. What every app has done so far.
        case automatic
        /// Fetch nothing until the app asks: `offerings()`, `customerInfo(fetchPolicy:)`,
        /// `fetchRemoteConfig()`, a purchase, a restore. For an app that may not reach the
        /// network on its own — a kids app whose play area is offline by rule, or any app
        /// that has told App Review it makes no requests outside one screen. A purchase made
        /// in this install is still seen at once: the StoreKit listener always runs.
        /// Analytics, which would send a session at launch, must be `.off` as well.
        case onDemand
    }

    public struct Configuration: @unchecked Sendable {
        public var apiKey: String
        public var appUserID: String?
        public var baseURL: URL
        public var logLevel: HorseLogLevel
        /// Finish transactions after a successful server sync (default). Set false if the app
        /// delivers content itself and calls `finish()` on its own.
        public var finishTransactions: Bool
        /// What to do about purchases the **Apple ID already owns** when this app user id has
        /// never been seen with them (a reinstall, a new anonymous id, a second device):
        ///
        /// - `.onRestore` (default): nothing happens until the user taps Restore Purchases (or
        ///   buys), or the app calls `syncPurchases()` itself (silent). Entitlements follow
        ///   *your* app user id, so a fresh install starts locked and the paywall is testable.
        ///   This is how the app behaved with RevenueCat.
        /// - `.automatic`: the SDK claims them silently at launch. Convenient, but a reinstall
        ///   unlocks itself and you can never see the paywall again on that device.
        ///
        /// Purchases made **in this install** — and renewals of them — are always recognised
        /// immediately, in both modes.
        public var restorePolicy: RestorePolicy
        /// When the SDK may reach the network. Default `.automatic`.
        public var startPolicy: StartPolicy
        public var userDefaults: UserDefaults
        /// Product analytics: sessions, screens, the paywall funnel and `track` (§7.10 of the
        /// server design). On by default — the paywall funnel is the reason the SDK exists next to
        /// StoreKit — and `.off` sends nothing at all, not even a session.
        public var analytics: Analytics
        /// How screens are named. `.automatic` swizzles `UIViewController.viewDidAppear` and uses
        /// the class name; SwiftUI needs `.horseScreen("…")` either way, since one hosting
        /// controller is the whole app.
        public var screenTracking: ScreenTracking

        public init(apiKey: String, appUserID: String? = nil, baseURL: URL, logLevel: HorseLogLevel = .warn, finishTransactions: Bool = true, restorePolicy: RestorePolicy = .onRestore, startPolicy: StartPolicy = .automatic, userDefaults: UserDefaults = .standard, analytics: Analytics = .on, screenTracking: ScreenTracking = .manual) {
            self.apiKey = apiKey; self.appUserID = appUserID; self.baseURL = baseURL; self.logLevel = logLevel; self.finishTransactions = finishTransactions; self.restorePolicy = restorePolicy; self.userDefaults = userDefaults; self.analytics = analytics; self.screenTracking = screenTracking; self.startPolicy = startPolicy
            }
    }

    public static let customerInfoDidChangeNotification = Notification.Name("HorseCustomerInfoDidChange")
    public static let remoteConfigDidChangeNotification = Notification.Name("HorseRemoteConfigDidChange")

    nonisolated(unsafe) private static var _shared: Horse?
    /// The configured instance. Usable from any thread (like `Purchases.shared`); its
    /// mutable state lives on the main actor, its async methods can be awaited from anywhere.
    nonisolated public static var shared: Horse {
        guard let s = _shared else { fatalError("Horse.configure(apiKey:) must be called before using Horse.shared") }
        return s
    }
    nonisolated public static var isConfigured: Bool { _shared != nil }

    /// Configure once at launch, on the main thread (app delegate / App init — where you'd
    /// call `Purchases.configure`). Loads the cache immediately, then refreshes from the
    /// server and syncs the device's StoreKit transactions in the background.
    @discardableResult
    nonisolated public static func configure(apiKey: String, appUserID: String? = nil, baseURL: URL, logLevel: HorseLogLevel = .warn, restorePolicy: RestorePolicy = .onRestore) -> Horse {
        configure(with: Configuration(apiKey: apiKey, appUserID: appUserID, baseURL: baseURL, logLevel: logLevel, restorePolicy: restorePolicy))
    }

    @discardableResult
    nonisolated public static func configure(with configuration: Configuration) -> Horse {
        precondition(Thread.isMainThread, "Horse.configure must be called on the main thread")
        if let existing = _shared {
            HorseLog.warn("Horse.configure called twice; ignoring the second call")
            return existing
        }
        HorseLog.level = configuration.logLevel
        // We are on the main thread; run the main-actor initialiser without a hop so
        // `Horse.shared` is usable synchronously on the next line (RevenueCat semantics).
        let t: Horse = onMainActorUnchecked { Horse(configuration: configuration) }
        _shared = t
        onMainActorUnchecked { t.start() }
        return t
    }

    public static func setLogHandler(_ handler: (@Sendable (HorseLogLevel, String) -> Void)?) { HorseLog.handler = handler }

    // MARK: State

    @Published public private(set) var customerInfo: CustomerInfo?
    /// Thread-agnostic mirror of `customerInfo` for synchronous checks from any context.
    /// Locked: analytics reads it off the main actor while `publish` replaces it.
    nonisolated private var latestInfo: CustomerInfo? {
        get { latestInfoBox.value }
        set { latestInfoBox.value = newValue }
    }
    private nonisolated let latestInfoBox = Locked<CustomerInfo?>(nil)
    public weak var delegate: HorseDelegate?
    nonisolated public private(set) var appUserID: String {
        get { appUserIDBox.value }
        set { appUserIDBox.value = newValue }
    }
    private nonisolated let appUserIDBox: Locked<String>
    nonisolated public var isAnonymous: Bool { appUserID.hasPrefix(Horse.anonymousPrefix) }
    public var appAccountToken: UUID? { customerInfo.flatMap { UUID(uuidString: $0.appAccountToken) } }
    /// Last known customer info (cache), readable from any thread.
    nonisolated public var latestCustomerInfo: CustomerInfo? { latestInfo }

    /// Remote config for this user (cached; refreshed at launch, on foreground, after logIn).
    /// Read from any thread: `Horse.shared.remoteConfig.string("paywall_headline")`.
    nonisolated public var remoteConfig: RemoteConfig { latestConfig }
    @Published public private(set) var remoteConfigValues: RemoteConfig = .empty
    nonisolated private var latestConfig: RemoteConfig {
        get { latestConfigBox.value }
        set { latestConfigBox.value = newValue }
    }
    private nonisolated let latestConfigBox = Locked<RemoteConfig>(.empty)
    private var lastConfigFetch: Date = .distantPast
    private var lastCustomerInfoFetch: Date = .distantPast
    /// When this launch began — anything purchased before it is pre-existing, not new activity.
    private let sessionStart = Date()
    private var configTask: Task<RemoteConfig, Never>?

    let configuration: Configuration
    let api: HorseAPI
    let storage: HorseStorage
    /// Paywall shown/closed events and the presented paywall (Paywalls.swift).
    let paywalls: PaywallReporter
    /// Product analytics: sessions, screens, the paywall funnel, `track` (Analytics.swift).
    /// `nil` when the app configured `analytics: .off`.
    private(set) var analytics: AnalyticsRecorder?
    /// Active entitlement ids as of the last publish, to tell a gain from a loss.
    private var lastActiveEntitlements: Set<String> = []
    private var config: ConfigResponse?
    private var updatesTask: Task<Void, Never>?
    private var cachedOfferings: (at: Date, value: Offerings)?
    private var continuations: [UUID: AsyncStream<CustomerInfo>.Continuation] = [:]
    private var syncInFlight: Task<CustomerInfo?, Never>?
    /// Stored on devices and on the server, so it keeps its pre-rename spelling: the SDK
    /// recognises anonymous ids by it, and ids created before the rename carry it.
    nonisolated static let anonymousPrefix = "$TallyAnonymousID:"

    init(configuration: Configuration) {
        self.configuration = configuration
        let api = HorseAPI(baseURL: configuration.baseURL, apiKey: configuration.apiKey)
        let storage = HorseStorage(defaults: configuration.userDefaults, apiKey: configuration.apiKey)
        self.api = api
        self.storage = storage
        self.paywalls = PaywallReporter(storage: storage) { appUserID, events, environment in
            try await api.postPaywallEvents(appUserID, events: events, environment: environment)
        }
        let appUserID: String
        if let provided = configuration.appUserID, !provided.isEmpty {
            appUserID = provided
        } else if let stored = storage.appUserID {
            appUserID = stored
        } else {
            let anon = storage.anonymousID ?? (Horse.anonymousPrefix + UUID().uuidString.lowercased())
            storage.anonymousID = anon
            appUserID = anon
        }
        self.appUserIDBox = Locked(appUserID)
        storage.appUserID = appUserID
        self.config = storage.loadConfig()
        if let cached = storage.loadCustomerInfo(), cached.originalAppUserId == appUserID || cached.originalAppUserId == storage.anonymousID {
            self.customerInfo = cached
            self.latestInfo = cached
        }
        if let cfg = storage.loadRemoteConfig() {
            self.remoteConfigValues = cfg
            self.latestConfig = cfg
        }
        self.lastActiveEntitlements = Set((self.customerInfo?.entitlements.active ?? [:]).keys)
        if configuration.analytics == .on {
            let store = EventStore(apiKey: configuration.apiKey)
            let reporter = EventReporter(
                store: store,
                send: { appUserID, body in try await api.postEvents(appUserID, body: body) },
                // A 4xx is the server saying this batch is wrong, not that it is busy: retrying it
                // would mean retrying for the life of the install.
                isPermanent: { error in
                    if case let HorseError.server(status, _, _) = error { return status >= 400 && status < 500 }
                    return false
                }
            )
            self.analytics = AnalyticsRecorder(
                storage: storage,
                reporter: reporter,
                device: DeviceInfo.analyticsFields,
                context: { [weak self] in
                    let active = self?.latestInfo?.entitlements.active ?? [:]
                    return AnalyticsRecorder.Context(appUserID: self?.appUserID ?? "", entitlements: Array(active.keys).sorted(), entitled: !active.isEmpty)
                }
            )
            // First or updated launch now, before anything the app does can come first.
            self.analytics?.noteLaunch()
        }
    }

    /// Stream of customer info updates (fires with the current value first).
    public var customerInfoStream: AsyncStream<CustomerInfo> {
        AsyncStream { continuation in
            let id = UUID()
            continuations[id] = continuation
            if let ci = customerInfo { continuation.yield(ci) }
            continuation.onTermination = { [weak self] _ in
                Task { @MainActor in self?.continuations[id] = nil }
            }
        }
    }

    func publish(_ info: CustomerInfo) {
        customerInfo = info
        latestInfo = info
        storage.saveCustomerInfo(info)
        noteEntitlementChanges(info)
        delegate?.horse(self, didUpdate: info)
        for c in continuations.values { c.yield(info) }
        NotificationCenter.default.post(name: Horse.customerInfoDidChangeNotification, object: self)
    }

    func start() {
        // A purchase made in this install must be recognised whatever the policy, and
        // watching StoreKit costs no request.
        updatesTask = Task.detached(priority: .background) { [weak self] in
            for await result in Transaction.updates {
                guard let self else { return }
                await self.handleTransactionUpdate(result)
            }
        }
        guard configuration.startPolicy == .automatic else {
            HorseLog.info("startPolicy is onDemand: nothing is fetched until the app asks")
            return
        }
        #if canImport(UIKit) && !os(watchOS)
        if configuration.screenTracking == .automatic, configuration.analytics == .on {
            ScreenReporter.enableAutomatic { [weak self] name in
                MainActor.assumeIsolated { self?.analytics?.screen(name) }
            }
        }
        #endif
        // Refresh config, customer, and sync StoreKit state; then listen for updates forever.
        Task { [weak self] in
            guard let self else { return }
            // Before anything else: the queue from the last run, the install's first/updated
            // launch, and a session. Analytics must not wait on the network to start counting.
            await self.analytics?.start()
            await self.refreshConfig()
            _ = try? await self.fetchCustomerInfoFromServer()
            _ = await self.fetchRemoteConfig()
            // Only claim what the Apple ID already owns when the app opted into that; the
            // default is to wait for an explicit Restore Purchases (or a new purchase).
            if self.configuration.restorePolicy == .automatic { await self.syncTransactionsIfNeeded(force: false) }
        }
        #if canImport(UIKit) && !os(watchOS)
        NotificationCenter.default.addObserver(forName: UIApplication.willEnterForegroundNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                await self.retryPending()
                if self.configuration.restorePolicy == .automatic { await self.syncTransactionsIfNeeded(force: false) }
                // Always re-read entitlements on foreground (throttled): the server may have
                // changed them without anything changing on the device — a refund, a support
                // grant, or a testing block. Without this, such changes only land on a cold
                // launch, because the transaction sync short-circuits when StoreKit is unchanged.
                if Date().timeIntervalSince(self.lastCustomerInfoFetch) > 60 {
                    _ = try? await self.fetchCustomerInfoFromServer()
                }
                _ = await self.fetchRemoteConfig()
            }
        }
        // `willEnterForeground`, not `didBecomeActive`: the latter also fires on a cold launch,
        // which reported $app_open (and a session) twice at every start.
        NotificationCenter.default.addObserver(forName: UIApplication.willEnterForegroundNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.analytics?.appWillEnterForeground() }
        }
        // Events wait a moment to go out together; don't let a backgrounded app sit on them.
        NotificationCenter.default.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in
                await self?.paywalls.flush()
                await self?.analytics?.appDidEnterBackground()
            }
        }
        #endif
    }

    private func refreshConfig() async {
        do {
            let c = try await api.config()
            config = c
            storage.saveConfig(c)
        } catch {
            HorseLog.warn("config refresh failed: \(error.localizedDescription)")
        }
    }

    // MARK: Customer info

    public enum FetchPolicy: Sendable { case cachedOrFetched, fetchCurrent, cachedOnly }

    /// Customer info according to the policy. `.cachedOrFetched` returns the cache when it is
    /// younger than 5 minutes; `.fetchCurrent` always asks the server (falls back to cache +
    /// local StoreKit state on failure).
    public func customerInfo(fetchPolicy: FetchPolicy = .cachedOrFetched) async throws -> CustomerInfo {
        if configuration.startPolicy == .onDemand { await retryPending() }
        switch fetchPolicy {
        case .cachedOnly:
            if let ci = customerInfo { return ci }
            return await localOnlyCustomerInfo()
        case .cachedOrFetched:
            if let ci = customerInfo, ci.isFromServer, Date().timeIntervalSince(ci.requestDate) < 300 { return ci }
            fallthrough
        case .fetchCurrent:
            do {
                return try await fetchCustomerInfoFromServer()
            } catch {
                HorseLog.warn("customerInfo fetch failed, using cache/local: \(error.localizedDescription)")
                if let ci = customerInfo { return ci }
                return await localOnlyCustomerInfo()
            }
        }
    }

    /// Non-blocking convenience for gating UI: last known state (cache), locally re-checked.
    /// Safe to call from any thread.
    nonisolated public func isEntitled(_ identifier: String) -> Bool { latestInfo?.isEntitled(identifier) ?? false }

    @discardableResult
    private func fetchCustomerInfoFromServer() async throws -> CustomerInfo {
        var info = try await api.getOrCreateCustomer(appUserID)
        lastCustomerInfoFetch = Date()
        info = await mergedWithLocal(info)
        publish(info)
        return info
    }

    /// Merge the device's own StoreKit state into a server answer.
    ///
    /// With `.automatic` this is a safety net *and* a discovery path: anything StoreKit knows
    /// that the server doesn't is queued for sync. With the default `.onRestore` the device
    /// must not hand out entitlements the server didn't grant — otherwise a reinstall would
    /// unlock itself, which is exactly what an explicit restore is for. The offline case is
    /// unaffected: when the server can't be reached at all we still serve the cached info.
    private func mergedWithLocal(_ server: CustomerInfo) async -> CustomerInfo {
        guard configuration.restorePolicy == .automatic else { return server }
        let local = await LocalEntitlements.snapshot(config: config)
        if !local.entitlements.isEmpty && local.entitlements.keys.contains(where: { server.entitlements.active[$0] == nil }) {
            HorseLog.info("device has entitlements the server lacks; scheduling sync")
            Task { await self.syncTransactionsIfNeeded(force: true) }
        }
        return LocalEntitlements.merge(server: server, local: local)
    }

    private func localOnlyCustomerInfo() async -> CustomerInfo {
        // Under .onRestore a fresh install must not unlock from StoreKit's current
        // entitlements — those are what Restore Purchases is for. Serving them here
        // (the "server unreachable" fallback) is how a sandbox device with an old
        // subscription would skip the paywall on every reinstall.
        let local: LocalEntitlements.Snapshot
        if configuration.restorePolicy == .automatic {
            local = await LocalEntitlements.snapshot(config: config)
        } else {
            local = LocalEntitlements.Snapshot()
        }
        let info = LocalEntitlements.standalone(appUserID: appUserID, local: local, appAccountToken: customerInfo?.appAccountToken ?? "")
        publish(info)
        return info
    }

    // MARK: Identity

    /// Identify the user. Anonymous purchases are merged into the new id (server-side alias).
    @discardableResult
    public func logIn(_ newAppUserID: String) async throws -> (customerInfo: CustomerInfo, created: Bool) {
        let trimmed = newAppUserID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw HorseError.invalidResponse }
        if trimmed == appUserID, let ci = customerInfo { return (ci, false) }
        // Events carry whoever was current when they happened; flush before the id changes.
        await analytics?.customerWillChange()
        let previous = appUserID
        let info: CustomerInfo
        if previous.hasPrefix(Horse.anonymousPrefix) {
            info = try await api.alias(previous, to: trimmed)
        } else {
            info = try await api.getOrCreateCustomer(trimmed)
        }
        appUserID = trimmed
        storage.appUserID = trimmed
        cachedOfferings = nil
        let merged = await mergedWithLocal(info)
        publish(merged)
        // Logging in identifies a user; it does not by itself claim whatever the Apple ID owns.
        // Call `syncPurchases()` after login if that is what the app wants.
        if configuration.restorePolicy == .automatic { await syncTransactionsIfNeeded(force: true) }
        _ = await fetchRemoteConfig(force: true)
        return (merged, info.firstSeen.timeIntervalSinceNow > -60)
    }

    /// Back to a fresh anonymous id. Purchases stay with the identified user on the server;
    /// StoreKit still knows this device's purchases, so `restorePurchases()` brings them back.
    @discardableResult
    public func logOut() async throws -> CustomerInfo {
        await analytics?.customerWillChange()
        let anon = Horse.anonymousPrefix + UUID().uuidString.lowercased()
        storage.anonymousID = anon
        appUserID = anon
        storage.appUserID = anon
        storage.clearCustomerInfo()
        storage.clearRemoteConfig()
        storage.lastSyncFingerprint = nil
        cachedOfferings = nil
        customerInfo = nil
        latestInfo = nil
        latestConfig = .empty
        remoteConfigValues = .empty
        let info = try await fetchCustomerInfoFromServer()
        _ = await fetchRemoteConfig(force: true)
        return info
    }

    // MARK: Access codes

    /// Redeem an access code made in the Horse Revenue dashboard: its entitlement for a while
    /// (or for life), no purchase. With the `token` an earlier redemption returned, it instead
    /// moves that access to this install (a new phone, a reinstall) without using the code
    /// again, which is why the token is worth keeping somewhere a new install finds it.
    ///
    /// Throws `RedeemCodeError` when the code can't be redeemed (`.discountCode` when it is an
    /// offering's promo code rather than an access code), `HorseError.network` when offline.
    @discardableResult
    public func redeem(code: String, token: String? = nil) async throws -> (customerInfo: CustomerInfo, redemption: CodeRedemption) {
        let trimmed = code.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw RedeemCodeError.invalid }
        let response = try await api.redeem(appUserID, code: trimmed, token: token)
        lastCustomerInfoFetch = Date()
        let info = await mergedWithLocal(response.customerInfo)
        publish(info)
        analytics?.record(EventRules.Name.codeRedeemed, props: ["entitlement_id": response.redemption.entitlementId, "moved": response.redemption.moved])
        return (info, response.redemption)
    }

    // MARK: Offerings

    /// Offerings with StoreKit products resolved. Cached for 5 minutes.
    public func offerings() async throws -> Offerings {
        if configuration.startPolicy == .onDemand { await retryPending() }
        if let c = cachedOfferings, Date().timeIntervalSince(c.at) < 300 { return c.value }
        let wire = try await api.offerings(appUserID: appUserID)
        let productIds = Set(wire.offerings.flatMap { $0.packages.map(\.platformProductIdentifier) })
        let products: [Product]
        do {
            products = productIds.isEmpty ? [] : try await Product.products(for: productIds)
        } catch {
            throw HorseError.storeKit(underlying: error.localizedDescription)
        }
        let byId = Dictionary(uniqueKeysWithValues: products.map { ($0.id, $0) })
        var all: [String: Offering] = [:]
        for o in wire.offerings {
            var packages: [Package] = []
            for p in o.packages {
                guard let product = byId[p.platformProductIdentifier] else {
                    HorseLog.warn("offering \(o.identifier): product \(p.platformProductIdentifier) not returned by StoreKit (not in ASC / not approved / wrong bundle) — skipped")
                    continue
                }
                packages.append(Package(identifier: p.identifier, packageType: PackageType(rawValue: p.packageType) ?? .custom, storeProduct: product, offeringIdentifier: o.identifier))
            }
            all[o.identifier] = Offering(identifier: o.identifier, serverDescription: o.description, metadata: o.metadata, availablePackages: packages, paywallVersion: o.paywall?.version, mayHavePaywall: !o.saysPaywall)
        }
        let offerings = Offerings(all: all, current: wire.currentOfferingId.flatMap { all[$0] }, placements: wire.placements)
        cachedOfferings = (Date(), offerings)
        // The current offering's design and its images, so the paywall opens fully drawn.
        if let current = offerings.current, current.hasPaywall { prefetchPaywall(for: current) }
        analytics?.record(EventRules.Name.offeringsFetched, props: ["count": all.count], offeringId: wire.currentOfferingId)
        return offerings
    }

    public func invalidateOfferingsCache() { cachedOfferings = nil }

    /// Load arbitrary StoreKit products by id (for paywalls not driven by offerings).
    public func products(_ identifiers: [String]) async throws -> [Product] {
        do { return try await Product.products(for: identifiers) } catch { throw HorseError.storeKit(underlying: error.localizedDescription) }
    }

    // MARK: Purchasing

    /// Purchase a package from an offering. The purchase is credited to that offering's paywall
    /// (with the placement `paywallShown` gave it, if it is the presented paywall).
    public func purchase(package: Package) async throws -> PurchaseResult {
        try await purchase(product: package.storeProduct, options: [], paywall: paywalls.context(forPackageFrom: package.offeringIdentifier))
    }

    /// Purchase a StoreKit product. Attaches the customer's appAccountToken so Apple's
    /// server notifications name this customer, syncs the signed transaction, then finishes it.
    /// Credited to the presented paywall when `paywallShown` reported one in the last 30 minutes.
    /// On visionOS the purchase is confirmed in the scene of the app's key window.
    public func purchase(product: Product, options: Set<Product.PurchaseOption> = []) async throws -> PurchaseResult {
        try await purchase(product: product, options: options, paywall: paywalls.contextForProduct())
    }

    /// `paywall` is decided when the purchase starts: the paywall on screen then gets the credit.
    /// `winBackOfferID` names the win-back offer in `options`, for the analytics events.
    func purchase(product: Product, options: Set<Product.PurchaseOption>, paywall: PaywallContext?, winBackOfferID: String? = nil) async throws -> PurchaseResult {
        let opts = Self.withAppAccountToken(appAccountToken, options)
        let props = WinBackEligibility.purchaseProps(productID: product.id, winBackOfferID: winBackOfferID)
        analytics?.record(EventRules.Name.purchaseStarted, props: props, offeringId: paywall?.offeringId, placement: paywall?.placement)
        let result: Product.PurchaseResult
        do {
            #if os(visionOS)
            result = try await product.purchase(confirmIn: Self.purchaseScene(), options: opts)
            #else
            result = try await product.purchase(options: opts)
            #endif
        } catch StoreKitError.userCancelled {
            analytics?.record(EventRules.Name.purchaseCancelled, props: props, offeringId: paywall?.offeringId, placement: paywall?.placement)
            throw HorseError.purchaseCancelled
        } catch {
            // The StoreKit error, not ours: "why did it fail" is the question this answers, and
            // the answer is usually the same handful of reasons (no payment method, parental
            // controls, network).
            analytics?.record(EventRules.Name.purchaseFailed, props: props.merging(["error": error.localizedDescription]) { $1 }, offeringId: paywall?.offeringId, placement: paywall?.placement)
            throw HorseError.storeKit(underlying: error.localizedDescription)
        }
        switch result {
        case .userCancelled:
            analytics?.record(EventRules.Name.purchaseCancelled, props: props, offeringId: paywall?.offeringId, placement: paywall?.placement)
            let ci: CustomerInfo
            if let cached = customerInfo { ci = cached } else { ci = try await customerInfo(fetchPolicy: .cachedOnly) }
            return PurchaseResult(customerInfo: ci, transaction: nil, userCancelled: true, syncedWithServer: true)
        case .pending:
            analytics?.record(EventRules.Name.purchaseFailed, props: props.merging(["error": "pending"]) { $1 }, offeringId: paywall?.offeringId, placement: paywall?.placement)
            throw HorseError.purchasePending
        case .success(let verification):
            analytics?.record(EventRules.Name.purchaseSucceeded, props: props, offeringId: paywall?.offeringId, placement: paywall?.placement)
            let jws = verification.jwsRepresentation
            let tx: Transaction? = { if case .verified(let t) = verification { return t } else { return nil } }()
            if tx == nil { HorseLog.warn("StoreKit returned an unverified transaction; the server will verify it against Apple") }
            do {
                let info = try await postTransactions([jws], isRestore: false, paywall: paywall)
                if configuration.finishTransactions { await tx?.finish() }
                return PurchaseResult(customerInfo: info, transaction: tx, userCancelled: false, syncedWithServer: true)
            } catch {
                // Server unreachable: unlock from local StoreKit state, keep the transaction
                // unfinished + queued so it reaches the server later.
                HorseLog.warn("purchase sync failed (\(error.localizedDescription)); unlocking locally and queuing")
                storage.pendingTransactions.append(jws)
                let info = await localFallbackAfterPurchase(productID: product.id)
                return PurchaseResult(customerInfo: info, transaction: tx, userCancelled: false, syncedWithServer: false)
            }
        @unknown default:
            throw HorseError.invalidResponse
        }
    }

    /// The options a purchase is made with: the app's, plus the customer's appAccountToken unless
    /// the app gave one itself — whatever else is in there (a win-back offer) stays.
    nonisolated static func withAppAccountToken(_ token: UUID?, _ options: Set<Product.PurchaseOption>) -> Set<Product.PurchaseOption> {
        var opts = options
        if let token, !opts.contains(where: { "\($0)".contains("appAccountToken") }) {
            opts.insert(.appAccountToken(token))
        }
        return opts
    }

    #if os(visionOS)
    /// visionOS sells nothing without a scene to confirm the purchase in, and the SDK has no view to
    /// take one from. The app's key window is where the last tap landed; with none key, any scene in
    /// the foreground will do.
    private static func purchaseScene() throws -> UIScene {
        // Asked for by name: `UIApplication.shared` does not compile for an app extension, and the
        // rest of the package does. Where there is no application, the purchase fails below instead.
        let app = UIApplication.value(forKey: "sharedApplication") as? UIApplication
        let foreground = app?.connectedScenes.filter { $0.activationState == .foregroundActive } ?? []
        if let key = foreground.first(where: { ($0 as? UIWindowScene)?.keyWindow?.isKeyWindow == true }) { return key }
        if let any = foreground.first { return any }
        throw NoPurchaseScene()
    }

    private struct NoPurchaseScene: LocalizedError {
        var errorDescription: String? { "no scene in the foreground to confirm the purchase in" }
    }
    #endif

    private func localFallbackAfterPurchase(productID: String? = nil) async -> CustomerInfo {
        var local = await LocalEntitlements.snapshot(config: config)
        // A failed sync of one product must not import every other purchase the Apple ID
        // already owns — that would restore a previous subscription as a side effect.
        if configuration.restorePolicy == .onRestore, let productID {
            local.purchased = local.purchased.intersection([productID])
            local.activeSubscriptions = local.activeSubscriptions.intersection([productID])
            local.entitlements = local.entitlements.filter { $0.value.productIdentifier == productID }
        }
        let info: CustomerInfo
        if let server = customerInfo { info = LocalEntitlements.merge(server: server, local: local) }
        else { info = LocalEntitlements.standalone(appUserID: appUserID, local: local, appAccountToken: "") }
        publish(info)
        return info
    }

    /// Claim every purchase this Apple ID owns for the current app user id, **silently** —
    /// RevenueCat's `syncPurchases`. Reads StoreKit's own records and never contacts the App
    /// Store, so it is safe at launch or right after a login; under `.onRestore` it is how an
    /// app claims pre-existing purchases without a Restore tap. Same as
    /// `syncPurchases(isRestore: true)`.
    ///
    /// It only sees what StoreKit already has on this device. A purchase StoreKit doesn't
    /// know about yet needs `restorePurchases()`, from a Restore button.
    @discardableResult
    public func syncPurchases() async throws -> CustomerInfo {
        try await syncPurchases(isRestore: true)
    }

    /// Restore Purchases — **only in response to the user tapping Restore**. Asks the App Store
    /// to sync first (`AppStore.sync()`), which can show the Apple ID sign-in or password
    /// prompt, then claims everything the Apple ID owns as `syncPurchases()` does. The only
    /// HorseKit call that contacts the App Store.
    @discardableResult
    public func restorePurchases() async throws -> CustomerInfo {
        analytics?.record(EventRules.Name.restore)
        do { try await AppStore.sync() } catch {
            HorseLog.warn("AppStore.sync failed: \(error.localizedDescription)")
        }
        return try await syncPurchases(isRestore: true)
    }

    /// Push the device's current StoreKit state to the server (no App Store prompt).
    /// `isRestore: true` also has the server refresh each subscription's status from Apple
    /// straight away rather than on its usual schedule — what a claim wants.
    @discardableResult
    public func syncPurchases(isRestore: Bool) async throws -> CustomerInfo {
        let local = await LocalEntitlements.snapshot(config: config)
        var jws = local.jws
        jws.append(contentsOf: storage.pendingTransactions)
        for tx in local.unfinished { /* unfinished are also in currentEntitlements when relevant */ _ = tx }
        if jws.isEmpty {
            let info = try await fetchCustomerInfoFromServer()
            return info
        }
        let info = try await postTransactions(Array(Set(jws)), isRestore: isRestore)
        storage.pendingTransactions = []
        if configuration.finishTransactions { for tx in local.unfinished { await tx.finish() } }
        storage.lastSyncFingerprint = fingerprint(local.jws)
        storage.lastSyncAt = Date()
        return info
    }

    // MARK: Product analytics

    /// Record something the app did: `Horse.shared.track("export_started", ["stems": 4])`.
    ///
    /// Names are `snake_case`, up to 48 characters, and may not start with `$` (those belong to
    /// the SDK). Properties take strings, numbers and booleans — at most 20, strings cut to 200
    /// characters. Nothing throws, nothing waits for the network: events go out in batches, and
    /// survive being offline, backgrounded or killed.
    ///
    /// Keep names and property keys to a fixed vocabulary. An id in a name (`user_8f3a1c`) is the
    /// one mistake that makes an events table useless: the server stops accepting new names past
    /// 200 per app, and says so in the dashboard.
    nonisolated public func track(_ name: String, _ properties: [String: Any]? = nil) {
        Task { @MainActor in self.analytics?.track(name, props: properties) }
    }

    /// Record that a screen appeared. SwiftUI: `.horseScreen("Paywall")` on the view instead.
    /// Repeating the current screen is ignored, so calling it from `onAppear` is safe.
    nonisolated public func screen(_ name: String) {
        Task { @MainActor in self.analytics?.screen(name) }
    }

    /// Send whatever analytics events are waiting, now. The SDK already does this every 10
    /// seconds, when the app backgrounds and when the customer changes; this is for tests and for
    /// an app that is about to do something drastic.
    public func flushEvents() async {
        await analytics?.flush()
    }

    /// Entitlements coming and going are funnel steps too — a trial converting, a refund, a
    /// support grant, a subscription lapsing — and they are the only ones the device can report
    /// the moment they happen.
    private func noteEntitlementChanges(_ info: CustomerInfo) {
        guard let analytics else {
            lastActiveEntitlements = Set(info.entitlements.active.keys)
            return
        }
        let now = Set(info.entitlements.active.keys)
        let before = lastActiveEntitlements
        lastActiveEntitlements = now
        // Nothing to say on the first publish of a launch: the cache was already in hand, and
        // every entitlement would read as newly gained.
        guard !before.isEmpty || !now.isEmpty, before != now else { return }
        for id in now.subtracting(before).sorted() {
            analytics.record(EventRules.Name.entitlementGained, props: ["entitlement_id": id])
        }
        for id in before.subtracting(now).sorted() {
            analytics.record(EventRules.Name.entitlementLost, props: ["entitlement_id": id])
        }
    }

    // MARK: Remote config

    /// Fetch this user's remote config from the server (throttled to once per 5 minutes unless
    /// `force`). Returns the cached config on failure — the app never blocks on this.
    @discardableResult
    public func fetchRemoteConfig(force: Bool = false) async -> RemoteConfig {
        if configuration.startPolicy == .onDemand { await retryPending() }
        if let t = configTask { return await t.value }
        if !force, Date().timeIntervalSince(lastConfigFetch) < 300 { return latestConfig }
        let task = Task<RemoteConfig, Never> { [weak self] in
            guard let self else { return .empty }
            do {
                let r = try await self.api.remoteConfig(self.appUserID)
                let cfg = RemoteConfig(values: r.params, experiments: r.experiments, fetchedAt: Date())
                self.lastConfigFetch = Date()
                self.analytics?.record(EventRules.Name.configFetched, props: ["params": r.params.count, "experiments": r.experiments.count])
                if cfg != self.latestConfig {
                    self.latestConfig = cfg
                    self.remoteConfigValues = cfg
                    self.storage.saveRemoteConfig(cfg)
                    NotificationCenter.default.post(name: Horse.remoteConfigDidChangeNotification, object: self)
                }
                return cfg
            } catch {
                HorseLog.warn("remote config fetch failed: \(error.localizedDescription)")
                return self.latestConfig
            }
        }
        configTask = task
        let cfg = await task.value
        configTask = nil
        return cfg
    }

    /// Puts this install on a side of a running experiment, from a link: a tester opening
    /// `<app>://…?experiment=onboarding_tour&variant=tour` to see the variant on their own phone,
    /// or an ad that opens the app. The side sticks like a drawn one, and the new values are here
    /// as soon as this returns (`remoteConfigDidChangeNotification` too). The person is left out
    /// of the test's results, since they chose their side. False when the server refused it (no
    /// such running experiment or variant) or couldn't be reached; nothing changes then.
    @discardableResult
    public func joinExperiment(_ experimentID: String, variant variantID: String) async -> Bool {
        do {
            let r = try await api.joinExperiment(appUserID, experimentID: experimentID, variantID: variantID)
            let cfg = RemoteConfig(values: r.params, experiments: r.experiments, fetchedAt: Date())
            lastConfigFetch = Date()
            if cfg != latestConfig {
                latestConfig = cfg
                remoteConfigValues = cfg
                storage.saveRemoteConfig(cfg)
                NotificationCenter.default.post(name: Horse.remoteConfigDidChangeNotification, object: self)
            }
            return cfg.experiments[experimentID] == variantID
        } catch {
            HorseLog.warn("joinExperiment(\(experimentID), \(variantID)) failed: \(error.localizedDescription)")
            return false
        }
    }

    // MARK: Attributes

    public func setAttributes(_ attributes: [String: String?]) async {
        do { try await api.setAttributes(appUserID, attributes) } catch { HorseLog.warn("setAttributes failed: \(error.localizedDescription)") }
    }
    public func setEmail(_ email: String?) async { await setAttributes(["$email": email]) }
    public func setDisplayName(_ name: String?) async { await setAttributes(["$displayName": name]) }
    public func setPushToken(_ token: String?) async { await setAttributes(["$apnsToken": token]) }

    // MARK: Apple Search Ads

    /// Sends this install's AdServices attribution token, unless the server already has Apple's
    /// answer for it. HorseKit's `collectAppleSearchAdsAttribution()` supplies the token, so
    /// HorseKitCore never links AdServices. `token` runs off the main actor:
    /// `AAAttribution.attributionToken()` makes a network call of its own.
    @_spi(Attribution)
    public func sendAppleSearchAdsToken(_ token: @escaping @Sendable () throws -> String) async {
        guard !storage.searchAdsDone, storage.searchAdsAttempts < Self.searchAdsMaxAttempts, !searchAdsInFlight else { return }
        searchAdsInFlight = true
        defer { searchAdsInFlight = false }
        let value: String
        do {
            value = try await Task.detached(priority: .utility) { try token() }.value
        } catch {
            // The simulator has no token; neither does a device without the App Store. Not an attempt.
            HorseLog.info("no Apple Search Ads token: \(error.localizedDescription)")
            return
        }
        do {
            let status = try await api.postSearchAdsToken(appUserID, token: value)
            if SearchAdsTokenResponse.isFinal(status) { storage.searchAdsDone = true } else { storage.searchAdsAttempts += 1 }
            HorseLog.info("Apple Search Ads attribution: \(status)")
        } catch {
            HorseLog.warn("Apple Search Ads token not sent: \(error.localizedDescription)")
        }
    }
    private static let searchAdsMaxAttempts = 10
    private var searchAdsInFlight = false

    // MARK: Internals

    /// Only a purchase passes `paywall`; restores, syncs, updates and the pending queue never do.
    private func postTransactions(_ jws: [String], isRestore: Bool, paywall: PaywallContext? = nil) async throws -> CustomerInfo {
        let resp = try await api.postTransactions(appUserID, signed: jws, isRestore: isRestore, paywall: paywall)
        if let s = resp.sync, !s.warnings.isEmpty { HorseLog.info("sync warnings: \(s.warnings.joined(separator: "; "))") }
        let merged = await mergedWithLocal(resp.customerInfo)
        publish(merged)
        return merged
    }

    private func fingerprint(_ jws: [String]) -> String {
        // Transaction ids + signed dates are enough to know whether the device state changed.
        let ids = jws.compactMap { s -> String? in
            let parts = s.split(separator: ".")
            guard parts.count == 3, let data = Data(base64URL: String(parts[1])), let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
            return "\(obj["transactionId"] ?? "")@\(obj["signedDate"] ?? "")"
        }.sorted()
        return ids.joined(separator: ",")
    }

    /// Sync StoreKit state to the server if it changed since the last sync (or daily), or if forced.
    private func syncTransactionsIfNeeded(force: Bool) async {
        if let inflight = syncInFlight { _ = await inflight.value; if !force { return } }
        let task = Task<CustomerInfo?, Never> { [weak self] in
            guard let self else { return nil }
            let local = await LocalEntitlements.snapshot(config: self.config)
            let fp = self.fingerprint(local.jws)
            let stale = (self.storage.lastSyncAt.map { Date().timeIntervalSince($0) > 86_400 } ?? true)
            let pending = self.storage.pendingTransactions
            guard force || pending.count > 0 || !local.unfinished.isEmpty || fp != self.storage.lastSyncFingerprint || stale else { return self.customerInfo }
            if local.jws.isEmpty && pending.isEmpty { self.storage.lastSyncFingerprint = fp; self.storage.lastSyncAt = Date(); return self.customerInfo }
            do {
                let info = try await self.postTransactions(Array(Set(local.jws + pending)), isRestore: false)
                self.storage.pendingTransactions = []
                if self.configuration.finishTransactions { for tx in local.unfinished { await tx.finish() } }
                self.storage.lastSyncFingerprint = fp
                self.storage.lastSyncAt = Date()
                return info
            } catch {
                HorseLog.warn("transaction sync failed: \(error.localizedDescription)")
                return nil
            }
        }
        syncInFlight = task
        _ = await task.value
        syncInFlight = nil
    }

    func retryPending() async {
        let pending = storage.pendingTransactions
        guard !pending.isEmpty else { return }
        // Under .onRestore, never piggy-back the Apple ID's other current entitlements
        // onto a pending retry — that would silently restore a previous subscription.
        if configuration.restorePolicy == .onRestore {
            do {
                _ = try await postTransactions(pending, isRestore: false)
                storage.pendingTransactions = []
            } catch {
                HorseLog.warn("pending retry failed: \(error.localizedDescription)")
            }
            return
        }
        await syncTransactionsIfNeeded(force: true)
    }

    /// Should an incoming `Transaction.updates` entry be claimed for this app user id?
    ///
    /// StoreKit replays purchases the Apple ID already owns when the app is installed again —
    /// on a fresh install the active subscription arrives here, unfinished. Claiming it would
    /// unlock the app without the user ever restoring, which is what `.onRestore` exists to
    /// prevent. Anything that is genuinely new activity is still claimed: a purchase made in
    /// this session, and any update to a product this customer already owns (renewals,
    /// refunds, upgrades, Ask-to-Buy approvals).
    ///
    /// Use `originalPurchaseDate`, not `purchaseDate`. StoreKit sets `purchaseDate` to the
    /// latest renewal, and sandbox subscriptions renew every few minutes — so a reinstall
    /// would look like a brand-new purchase and unlock itself.
    nonisolated static func shouldClaim(purchaseDate: Date?, originalPurchaseDate: Date? = nil, productID: String, ownedProductIDs: Set<String>, policy: RestorePolicy, sessionStart: Date) -> Bool {
        if policy == .automatic { return true }
        if ownedProductIDs.contains(productID) { return true }
        let started = originalPurchaseDate ?? purchaseDate
        guard let started else { return false }
        return started >= sessionStart
    }

    private func handleTransactionUpdate(_ result: VerificationResult<Transaction>) async {
        // Renewals, Ask-to-Buy approvals, refunds, purchases made on other devices…
        let jws = result.jwsRepresentation
        let tx: Transaction? = { if case .verified(let t) = result { return t } else { return nil } }()
        if configuration.restorePolicy == .onRestore {
            guard let tx else {
                HorseLog.info("ignoring unverified transaction update — this app user id has to restore it")
                return
            }
            if !Horse.shouldClaim(purchaseDate: tx.purchaseDate, originalPurchaseDate: tx.originalPurchaseDate, productID: tx.productID, ownedProductIDs: Set(latestInfo?.allPurchasedProductIdentifiers ?? []), policy: configuration.restorePolicy, sessionStart: sessionStart) {
                HorseLog.info("ignoring replayed purchase \(tx.productID) — this app user id has to restore it")
                // Finish it anyway so StoreKit stops re-delivering it every launch; the purchase
                // stays with the Apple ID and Restore Purchases still finds it.
                if configuration.finishTransactions { await tx.finish() }
                return
            }
        }
        // Under .onDemand the app promised nothing leaves on the SDK's initiative, and a
        // renewal arrives whenever StoreKit feels like it — in a kids app, while a child is
        // playing. Queue it; the next call the app makes sends it.
        guard configuration.startPolicy == .automatic else {
            HorseLog.info("startPolicy is onDemand: queueing \(tx?.productID ?? "a transaction") until the app asks")
            storage.pendingTransactions.append(jws)
            return
        }
        do {
            _ = try await postTransactions([jws], isRestore: false)
            if configuration.finishTransactions { await tx?.finish() }
        } catch {
            HorseLog.warn("update sync failed, queued: \(error.localizedDescription)")
            storage.pendingTransactions.append(jws)
            // Don't import the Apple ID's other current entitlements on a failed
            // update — that would restore a previous subscription as a side effect.
            if configuration.restorePolicy == .automatic {
                _ = await localFallbackAfterPurchase()
            }
        }
    }
}

/// Runs a main-actor closure synchronously when we already are on the main thread
/// (asserted by the caller). Actor isolation is a compile-time construct; the thread is right.
@inline(__always)
private func onMainActorUnchecked<T>(_ body: @MainActor () -> T) -> T {
    assert(Thread.isMainThread)
    return withoutActuallyEscaping(body) { escapable in
        let f = unsafeBitCast(escapable, to: (() -> T).self)
        return f()
    }
}

extension Data {
    init?(base64URL: String) {
        var s = base64URL.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        while s.count % 4 != 0 { s.append("=") }
        self.init(base64Encoded: s)
    }
}
