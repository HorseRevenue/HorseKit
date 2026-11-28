import Foundation
import StoreKit

/// Thin HTTP client for the Horse Revenue API. Every request carries the app's public key plus
/// device metadata the dashboard shows (app version, platform, SDK version, storefront).
actor HorseAPI {
    let baseURL: URL
    let apiKey: String
    let session: URLSession
    /// Sent as `X-Tally-SDK-Version`. The server tailors a few answers to it (a paywall's win-back
    /// blocks go only to 1.8+, which can tell who may see them; `{{original_price_per_week}}` and
    /// its kin only to 1.9+, which can fill them in), so it moves with each release that changes
    /// what the SDK understands. From 1.12 it reads Google Play purchases (`play_store`, `paused`); the
    /// server sends older versions those as the App Store's and expired.
    nonisolated static let sdkVersion = "1.14.0"

    init(baseURL: URL, apiKey: String) {
        self.baseURL = baseURL
        self.apiKey = apiKey
        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = 20
        cfg.timeoutIntervalForResource = 40
        cfg.waitsForConnectivity = false
        self.session = URLSession(configuration: cfg)
    }

    private static let decoder: JSONDecoder = {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .millisecondsSince1970
        return d
    }()

    /// With `acceptErrors`, 4xx answers come back instead of being thrown (the caller reads
    /// the error's details itself).
    private func request(_ method: String, _ path: String, query: [URLQueryItem] = [], body: [String: Any]? = nil, headers: [String: String] = [:], acceptErrors: Bool = false) async throws -> (Data, HTTPURLResponse) {
        var url = baseURL.appendingPathComponent(path)
        if !query.isEmpty, var parts = URLComponents(url: url, resolvingAgainstBaseURL: false) {
            parts.queryItems = query
            url = parts.url ?? url
        }
        var req = URLRequest(url: url)
        req.httpMethod = method
        for (name, value) in headers { req.setValue(value, forHTTPHeaderField: name) }
        req.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        // `X-Tally-*` header names are the server's contract, unchanged by the SDK rename.
        req.setValue(DeviceInfo.platform, forHTTPHeaderField: "X-Tally-Platform")
        req.setValue(Self.sdkVersion, forHTTPHeaderField: "X-Tally-SDK-Version")
        req.setValue(DeviceInfo.appVersion, forHTTPHeaderField: "X-App-Version")
        req.setValue(DeviceInfo.appBuild, forHTTPHeaderField: "X-App-Build")
        if let country = await DeviceInfo.storefrontCountry() { req.setValue(country, forHTTPHeaderField: "X-Tally-Country") }
        if let body { req.httpBody = try JSONSerialization.data(withJSONObject: body) }
        do {
            let (data, resp) = try await session.data(for: req)
            guard let http = resp as? HTTPURLResponse else { throw HorseError.invalidResponse }
            if http.statusCode >= 400, !(acceptErrors && http.statusCode < 500) {
                let err = try? Self.decoder.decode(ErrorResponse.self, from: data)
                throw HorseError.server(status: http.statusCode, code: err?.error.code ?? "http_\(http.statusCode)", message: err?.error.message ?? String(data: data, encoding: .utf8) ?? "")
            }
            return (data, http)
        } catch let e as HorseError {
            throw e
        } catch {
            throw HorseError.network(underlying: error.localizedDescription)
        }
    }

    private func decode<T: Decodable>(_ type: T.Type, _ data: Data) throws -> T {
        do { return try Self.decoder.decode(T.self, from: data) } catch {
            HorseLog.error("decode failed: \(error)")
            throw HorseError.invalidResponse
        }
    }

    private static func encodeUserId(_ id: String) -> String {
        id.addingPercentEncoding(withAllowedCharacters: .alphanumerics.union(CharacterSet(charactersIn: "-._~"))) ?? id
    }

    func getOrCreateCustomer(_ appUserID: String) async throws -> CustomerInfo {
        let (data, _) = try await request("POST", "v1/customers/\(Self.encodeUserId(appUserID))", body: [:])
        return try decode(CustomerInfoResponse.self, data).customerInfo
    }

    func customerInfo(_ appUserID: String) async throws -> CustomerInfo {
        let (data, _) = try await request("GET", "v1/customers/\(Self.encodeUserId(appUserID))")
        return try decode(CustomerInfoResponse.self, data).customerInfo
    }

    func alias(_ appUserID: String, to newAppUserID: String) async throws -> CustomerInfo {
        let (data, _) = try await request("POST", "v1/customers/\(Self.encodeUserId(appUserID))/alias", body: ["newAppUserId": newAppUserID])
        return try decode(CustomerInfoResponse.self, data).customerInfo
    }

    /// `paywall` = the paywall a purchase came from; never sent with a restore.
    func postTransactions(_ appUserID: String, signed: [String], isRestore: Bool, paywall: PaywallContext? = nil) async throws -> SyncResponse {
        let body = Self.transactionsBody(signed: signed, isRestore: isRestore, paywall: paywall)
        let (data, _) = try await request("POST", "v1/customers/\(Self.encodeUserId(appUserID))/transactions", body: body)
        return try decode(SyncResponse.self, data)
    }

    static func transactionsBody(signed: [String], isRestore: Bool, paywall: PaywallContext?) -> [String: Any] {
        var body: [String: Any] = ["signedTransactions": signed, "isRestore": isRestore]
        if let paywall, !isRestore { body["paywall"] = paywall.json }
        return body
    }

    /// Paywall shown / closed events, for conversion per paywall. Answers 204.
    func postPaywallEvents(_ appUserID: String, events: [PaywallEvent], environment: String) async throws {
        _ = try await request("POST", "v1/customers/\(Self.encodeUserId(appUserID))/paywall-events", body: PaywallTracking.eventsBody(events, environment: environment))
    }

    /// One batch of analytics events (server design §7.10). Answers 204; a 4xx means the batch
    /// will never be accepted, which `EventReporter` treats as permanent.
    func postEvents(_ appUserID: String, body: [String: Any]) async throws {
        _ = try await request("POST", "v1/customers/\(Self.encodeUserId(appUserID))/events", body: body)
    }

    func setAttributes(_ appUserID: String, _ attributes: [String: String?]) async throws {
        var body: [String: Any] = [:]
        for (k, v) in attributes { body[k] = v ?? NSNull() }
        _ = try await request("POST", "v1/customers/\(Self.encodeUserId(appUserID))/attributes", body: ["attributes": body])
    }

    /// Apple Search Ads: this install's AdServices token. The answer's `status` says whether the SDK is done.
    func postSearchAdsToken(_ appUserID: String, token: String) async throws -> String {
        let (data, _) = try await request("POST", "v1/customers/\(Self.encodeUserId(appUserID))/attribution/apple-search-ads", body: ["token": token])
        return try decode(SearchAdsTokenResponse.self, data).status
    }

    func redeem(_ appUserID: String, code: String, token: String?) async throws -> RedeemResponse {
        var body: [String: Any] = ["code": code]
        if let token { body["token"] = token }
        let (data, http) = try await request("POST", "v1/customers/\(Self.encodeUserId(appUserID))/redeem", body: body, acceptErrors: true)
        if http.statusCode < 400 { return try decode(RedeemResponse.self, data) }
        let err = try? Self.decoder.decode(ErrorResponse.self, from: data)
        switch err?.error.code {
        case "code_not_found": throw RedeemCodeError.invalid
        case "code_disabled": throw RedeemCodeError.disabled
        case "code_expired": throw RedeemCodeError.expired
        case "code_used_up": throw RedeemCodeError.usedUp
        case "rate_limited": throw RedeemCodeError.rateLimited
        case "discount_code":
            if let id = err?.error.details?["offeringId"]?.stringValue { throw RedeemCodeError.discountCode(offeringId: id) }
        default: break
        }
        throw HorseError.server(status: http.statusCode, code: err?.error.code ?? "http_\(http.statusCode)", message: err?.error.message ?? "")
    }

    func remoteConfig(_ appUserID: String) async throws -> RemoteConfigResponse {
        var body: [String: Any] = [:]
        if let build = Int(DeviceInfo.appBuild) { body["build"] = build }
        let (data, _) = try await request("POST", "v1/customers/\(Self.encodeUserId(appUserID))/config", body: body)
        return try decode(RemoteConfigResponse.self, data)
    }

    /// Put this install on a side of a running experiment; answers with the config as it now reads.
    func joinExperiment(_ appUserID: String, experimentID: String, variantID: String) async throws -> RemoteConfigResponse {
        let (data, _) = try await request("POST", "v1/customers/\(Self.encodeUserId(appUserID))/experiments/\(Self.encodeUserId(experimentID))", body: ["variantId": variantID])
        return try decode(RemoteConfigResponse.self, data)
    }

    /// With the user id the server can apply offering targeting per user (experiments); without it, only version/country rules.
    func offerings(appUserID: String? = nil) async throws -> OfferingsResponse {
        let (data, _) = try await request("GET", "v1/offerings", headers: appUserID.map { ["X-Tally-App-User-Id": Self.encodeUserId($0)] } ?? [:])
        return try decode(OfferingsResponse.self, data)
    }

    /// The offering's published paywall design (`draft`: the one being edited) in the best of
    /// `locales`, as the raw `paywall` object (it is cached as it came). Nil when it has none.
    func paywall(offeringId: String, locales: [String], draft: Bool) async throws -> Data? {
        var query = [URLQueryItem(name: "locales", value: locales.joined(separator: ","))]
        if draft { query.append(URLQueryItem(name: "draft", value: "1")) }
        let (data, http) = try await request("GET", "v1/paywalls/\(Self.encodeUserId(offeringId))", query: query, acceptErrors: true)
        if http.statusCode == 404 { return nil }
        if http.statusCode >= 400 {
            let err = try? Self.decoder.decode(ErrorResponse.self, from: data)
            throw HorseError.server(status: http.statusCode, code: err?.error.code ?? "http_\(http.statusCode)", message: err?.error.message ?? "")
        }
        guard let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any], let paywall = object["paywall"] else { throw HorseError.invalidResponse }
        return try JSONSerialization.data(withJSONObject: paywall)
    }

    func config() async throws -> ConfigResponse {
        let (data, _) = try await request("GET", "v1/config")
        return try decode(ConfigResponse.self, data)
    }
}

enum DeviceInfo {
    static var appVersion: String { Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "" }
    static var appBuild: String { Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "" }
    static var platform: String {
        let v = ProcessInfo.processInfo.operatingSystemVersion
        let ver = "\(v.majorVersion).\(v.minorVersion)"
        #if os(iOS)
        return "iOS \(ver)"
        #elseif os(macOS)
        return "macOS \(ver)"
        #elseif os(tvOS)
        return "tvOS \(ver)"
        #elseif os(watchOS)
        return "watchOS \(ver)"
        #elseif os(visionOS)
        return "visionOS \(ver)"
        #else
        return "unknown \(ver)"
        #endif
    }
    static func storefrontCountry() async -> String? { await Storefront.current?.countryCode }

    /// Just the numbers ("18.5"); the `X-Tally-Platform` header carries the name as well.
    static var osVersion: String {
        let v = ProcessInfo.processInfo.operatingSystemVersion
        return v.patchVersion > 0 ? "\(v.majorVersion).\(v.minorVersion).\(v.patchVersion)" : "\(v.majorVersion).\(v.minorVersion)"
    }

    /// The hardware ("iPhone16,2"), not the marketing name: a lookup table would be stale within
    /// a month of every September, and the dashboard can map it when it needs to.
    static var deviceModel: String {
        #if targetEnvironment(simulator)
        if let sim = ProcessInfo.processInfo.environment["SIMULATOR_MODEL_IDENTIFIER"] { return sim }
        #endif
        var sysinfo = utsname()
        guard uname(&sysinfo) == 0 else { return "" }
        return withUnsafeBytes(of: &sysinfo.machine) { raw in
            String(bytes: raw.prefix(while: { $0 != 0 }), encoding: .utf8) ?? ""
        }
    }

    static var localeIdentifier: String { Locale.current.identifier }

    /// The device facts the request headers do not already carry.
    static var analyticsFields: EventRules.DeviceFields {
        EventRules.DeviceFields(osVersion: osVersion, deviceModel: deviceModel.isEmpty ? nil : deviceModel, locale: localeIdentifier.isEmpty ? nil : localeIdentifier)
    }
}
