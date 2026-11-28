import Foundation

/// Persistence for the SDK: app user id, cached customer info / config, and the queue of
/// transactions that still need to reach the server. UserDefaults is enough (small, per app).
struct HorseStorage {
    private let defaults: UserDefaults
    private let prefix: String

    init(defaults: UserDefaults = .standard, apiKey: String) {
        self.defaults = defaults
        // Namespace by key so two apps sharing a suite (rare) don't collide. Keeps the
        // `tally.` prefix from before the SDK was renamed: installs already hold their
        // anonymous id and cached customer under it, and a new prefix would make each of
        // them a new customer, locked until they restore.
        self.prefix = "tally." + String(apiKey.suffix(8)) + "."
    }

    private func key(_ k: String) -> String { prefix + k }

    var appUserID: String? {
        get { defaults.string(forKey: key("appUserID")) }
        nonmutating set { defaults.set(newValue, forKey: key("appUserID")) }
    }
    var anonymousID: String? {
        get { defaults.string(forKey: key("anonymousID")) }
        nonmutating set { defaults.set(newValue, forKey: key("anonymousID")) }
    }

    func loadCustomerInfo() -> CustomerInfo? { load(CustomerInfo.self, "customerInfo") }
    func saveCustomerInfo(_ info: CustomerInfo) { save(info, "customerInfo") }
    func clearCustomerInfo() { defaults.removeObject(forKey: key("customerInfo")) }

    func loadConfig() -> ConfigResponse? { load(ConfigResponse.self, "config") }
    func saveConfig(_ c: ConfigResponse) { save(c, "config") }

    func loadRemoteConfig() -> RemoteConfig? { load(RemoteConfig.self, "remoteConfig") }
    func saveRemoteConfig(_ c: RemoteConfig) { save(c, "remoteConfig") }
    func clearRemoteConfig() { defaults.removeObject(forKey: key("remoteConfig")) }

    var lastSyncFingerprint: String? {
        get { defaults.string(forKey: key("syncFingerprint")) }
        nonmutating set { defaults.set(newValue, forKey: key("syncFingerprint")) }
    }
    var lastSyncAt: Date? {
        get { defaults.object(forKey: key("lastSyncAt")) as? Date }
        nonmutating set { defaults.set(newValue, forKey: key("lastSyncAt")) }
    }

    /// Apple Search Ads: the server has Apple's answer for this install (never send a token again).
    var searchAdsDone: Bool {
        get { defaults.bool(forKey: key("searchAdsDone")) }
        nonmutating set { defaults.set(newValue, forKey: key("searchAdsDone")) }
    }
    /// Launches that sent a token without a final answer; after a few, stop trying.
    var searchAdsAttempts: Int {
        get { defaults.integer(forKey: key("searchAdsAttempts")) }
        nonmutating set { defaults.set(newValue, forKey: key("searchAdsAttempts")) }
    }

    /// Paywalls seen on this install: offering id → the last local day ("2026-10-06") it was
    /// shown, kept for a few days. Tells whether a "shown" is the first of the day.
    var paywallShownDays: [String: String] {
        get { defaults.dictionary(forKey: key("paywallShownDays")) as? [String: String] ?? [:] }
        nonmutating set { defaults.set(newValue, forKey: key("paywallShownDays")) }
    }

    /// This install, for as long as the app is installed. Analytics key on it rather than on the
    /// customer, because `logIn` changes the customer and an install does not — a funnel keyed on
    /// the customer breaks in half the moment somebody signs in.
    var installID: String {
        get {
            if let existing = defaults.string(forKey: key("installID")) { return existing }
            let fresh = UUID().uuidString.lowercased()
            defaults.set(fresh, forKey: key("installID"))
            return fresh
        }
        nonmutating set { defaults.set(newValue, forKey: key("installID")) }
    }

    /// Analytics: event name (or screen) → the last local day it was seen, for `firstToday`.
    var eventDayMarks: [String: String] {
        get { defaults.dictionary(forKey: key("eventDays")) as? [String: String] ?? [:] }
        nonmutating set { defaults.set(newValue, forKey: key("eventDays")) }
    }
    /// The session in progress, so a quick relaunch continues it instead of starting a new one.
    var sessionID: String? {
        get { defaults.string(forKey: key("sessionID")) }
        nonmutating set { defaults.set(newValue, forKey: key("sessionID")) }
    }
    var sessionSeq: Int {
        get { defaults.integer(forKey: key("sessionSeq")) }
        nonmutating set { defaults.set(newValue, forKey: key("sessionSeq")) }
    }
    var sessionStartedAt: Date? {
        get { defaults.object(forKey: key("sessionStartedAt")) as? Date }
        nonmutating set { defaults.set(newValue, forKey: key("sessionStartedAt")) }
    }
    var sessionLastActivityAt: Date? {
        get { defaults.object(forKey: key("sessionLastActivityAt")) as? Date }
        nonmutating set { defaults.set(newValue, forKey: key("sessionLastActivityAt")) }
    }
    /// The version this install last ran, so an update can be told from a first run.
    var lastRunVersion: String? {
        get { defaults.string(forKey: key("lastRunVersion")) }
        nonmutating set { defaults.set(newValue, forKey: key("lastRunVersion")) }
    }

    /// JWS strings that failed to post; retried on launch / foreground / next purchase.
    var pendingTransactions: [String] {
        get { defaults.stringArray(forKey: key("pending")) ?? [] }
        nonmutating set {
            // Must be a real Array of String — an ArraySlice is not a property-list object and
            // makes UserDefaults throw (seen crashing an app on launch).
            let unique: [String] = Array(Array(Set(newValue)).suffix(200))
            defaults.set(unique, forKey: key("pending"))
        }
    }

    private func load<T: Decodable>(_ type: T.Type, _ k: String) -> T? {
        guard let data = defaults.data(forKey: key(k)) else { return nil }
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .millisecondsSince1970
        return try? dec.decode(T.self, from: data)
    }
    private func save<T: Encodable>(_ value: T, _ k: String) {
        let enc = JSONEncoder()
        enc.dateEncodingStrategy = .millisecondsSince1970
        if let data = try? enc.encode(value) { defaults.set(data, forKey: key(k)) }
    }
}
