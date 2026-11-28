import XCTest
@testable import HorseKitCore

final class ModelsTests: XCTestCase {
    func testDecodeCustomerInfo() throws {
        let json = """
        {"customerInfo":{"originalAppUserId":"u1","requestDate":1787000000000,"firstSeen":1780000000000,
         "entitlements":{"all":{"pro":{"identifier":"pro","isActive":true,"willRenew":true,"periodType":"normal","latestPurchaseDate":1786000000000,"originalPurchaseDate":1780000000000,"expirationDate":4102444800000,"store":"app_store","productIdentifier":"app.pro.monthly","isSandbox":false,"ownershipType":"PURCHASED"}},
                         "active":{"pro":{"identifier":"pro","isActive":true,"willRenew":true,"periodType":"normal","latestPurchaseDate":1786000000000,"originalPurchaseDate":1780000000000,"expirationDate":4102444800000,"store":"app_store","productIdentifier":"app.pro.monthly","isSandbox":false,"ownershipType":"PURCHASED"}}},
         "activeSubscriptions":["app.pro.monthly"],"allPurchasedProductIdentifiers":["app.pro.monthly"],"allExpirationDatesByProduct":{},"allPurchaseDatesByProduct":{},
         "latestExpirationDate":4102444800000,"subscriptions":{},"nonSubscriptions":[],"managementURL":"https://apps.apple.com/account/subscriptions","appAccountToken":"3fa85f64-5717-4562-b3fc-2c963f66afa6"}}
        """
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .millisecondsSince1970
        let r = try dec.decode(CustomerInfoResponse.self, from: Data(json.utf8))
        XCTAssertEqual(r.customerInfo.originalAppUserId, "u1")
        XCTAssertTrue(r.customerInfo.isEntitled("pro"))
        XCTAssertEqual(r.customerInfo.entitlements["pro"]?.productIdentifier, "app.pro.monthly")
        XCTAssertEqual(r.customerInfo.appAccountToken, "3fa85f64-5717-4562-b3fc-2c963f66afa6")
        // Round-trip through the cache encoder.
        let enc = JSONEncoder(); enc.dateEncodingStrategy = .millisecondsSince1970
        let data = try enc.encode(r.customerInfo)
        let again = try dec.decode(CustomerInfo.self, from: data)
        XCTAssertEqual(again, r.customerInfo)
    }

    func testDecodesGooglePlayAndWordsItDoesNotKnow() throws {
        let ent = { (store: String) in #"{"identifier":"pro","isActive":true,"willRenew":true,"periodType":"normal","latestPurchaseDate":1786000000000,"originalPurchaseDate":1780000000000,"expirationDate":4102444800000,"store":"\#(store)","productIdentifier":"pro:weekly","isSandbox":false,"ownershipType":"PURCHASED"}"# }
        let sub = { (status: String, store: String?) in #"{"productIdentifier":"pro:weekly","originalTransactionId":"gp_1","status":"\#(status)","isActive":false,"willRenew":false,"periodType":"normal","purchaseDate":1786000000000,"originalPurchaseDate":1780000000000,"isSandbox":false,"ownershipType":"PURCHASED""# + (store.map { #","store":"\#($0)"}"# } ?? "}") }
        let json = """
        {"originalAppUserId":"u1","requestDate":1787000000000,"firstSeen":1780000000000,
         "entitlements":{"all":{"pro":\(ent("play_store")),"x":\(ent("stripe"))},"active":{"pro":\(ent("play_store"))}},
         "subscriptions":{"a":\(sub("paused", "play_store")),"b":\(sub("on_vacation", nil))},"appAccountToken":""}
        """
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .millisecondsSince1970
        let info = try dec.decode(CustomerInfo.self, from: Data(json.utf8))
        XCTAssertEqual(info.entitlements["pro"]?.store, .playStore)
        XCTAssertEqual(info.entitlements["x"]?.store, .appStore, "an unknown store doesn't sink the whole answer")
        XCTAssertEqual(info.subscriptions["a"]?.status, .paused)
        XCTAssertEqual(info.subscriptions["a"]?.store, .playStore)
        XCTAssertEqual(info.subscriptions["b"]?.status, .expired)
        XCTAssertEqual(info.subscriptions["b"]?.store, .appStore, "servers before Play don't say")
        let enc = JSONEncoder(); enc.dateEncodingStrategy = .millisecondsSince1970
        XCTAssertEqual(try dec.decode(CustomerInfo.self, from: enc.encode(info)), info, "the cache keeps the store")
    }

    func testDecodeCodeRedemption() throws {
        let json = """
        {"customerInfo":{"originalAppUserId":"u1","requestDate":1787000000000,"firstSeen":1780000000000,
         "entitlements":{"all":{"pro":{"identifier":"pro","isActive":true,"willRenew":false,"periodType":"normal","latestPurchaseDate":1786000000000,"originalPurchaseDate":1786000000000,"store":"promotional","productIdentifier":"tally_promotional","isSandbox":false,"ownershipType":"PURCHASED"}},
                         "active":{"pro":{"identifier":"pro","isActive":true,"willRenew":false,"periodType":"normal","latestPurchaseDate":1786000000000,"originalPurchaseDate":1786000000000,"store":"promotional","productIdentifier":"tally_promotional","isSandbox":false,"ownershipType":"PURCHASED"}}},
         "activeSubscriptions":[],"allPurchasedProductIdentifiers":[],"subscriptions":{},"nonSubscriptions":[],"appAccountToken":"3fa85f64-5717-4562-b3fc-2c963f66afa6"},
         "redemption":{"code":"7KQ4-XM9P-R2DW","entitlementId":"pro","expiresAt":null,"redeemedAt":1786000000000,"token":"red_abc123def456ghi789","created":false,"moved":true}}
        """
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .millisecondsSince1970
        let r = try dec.decode(RedeemResponse.self, from: Data(json.utf8))
        XCTAssertTrue(r.customerInfo.isEntitled("pro"), "a lifetime code: no expiration")
        XCTAssertEqual(r.customerInfo.entitlements["pro"]?.store, .promotional)
        XCTAssertEqual(r.redemption.code, "7KQ4-XM9P-R2DW")
        XCTAssertNil(r.redemption.expirationDate)
        XCTAssertEqual(r.redemption.token, "red_abc123def456ghi789")
        XCTAssertFalse(r.redemption.isNew)
        XCTAssertTrue(r.redemption.moved)
    }

    func testErrorDetailsCarryTheDiscountOffering() throws {
        let json = #"{"error":{"code":"discount_code","message":"This code opens an offer","details":{"offeringId":"promo_save50"}}}"#
        let e = try JSONDecoder().decode(ErrorResponse.self, from: Data(json.utf8))
        XCTAssertEqual(e.error.details?["offeringId"]?.stringValue, "promo_save50")
        // Errors without details still decode.
        XCTAssertNil(try JSONDecoder().decode(ErrorResponse.self, from: Data(#"{"error":{"code":"x"}}"#.utf8)).error.details)
    }

    func testExpiredEntitlementIsNotEntitledEvenIfServerSaidActive() throws {
        let past = Date(timeIntervalSinceNow: -60)
        let e = EntitlementInfo(identifier: "pro", isActive: true, willRenew: false, periodType: .normal, latestPurchaseDate: past, originalPurchaseDate: past, expirationDate: past, store: .appStore, productIdentifier: "p", isSandbox: false)
        let ci = CustomerInfo(originalAppUserId: "u", requestDate: past, firstSeen: past, entitlements: EntitlementInfos(all: ["pro": e], active: ["pro": e]), activeSubscriptions: [], allPurchasedProductIdentifiers: [], latestExpirationDate: nil, subscriptions: [:], nonSubscriptions: [], managementURL: nil, appAccountToken: "", isFromServer: true)
        XCTAssertFalse(ci.isEntitled("pro"))
    }

    func testJSONValueMetadata() throws {
        let json = #"{"headline":"Go Pro","discount":40,"show":true,"nested":{"a":[1,2]}}"#
        let v = try JSONDecoder().decode([String: JSONValue].self, from: Data(json.utf8))
        let o = Offering(identifier: "default", serverDescription: "", metadata: v, availablePackages: [])
        XCTAssertEqual(o.getMetadataValue(for: "headline", default: ""), "Go Pro")
        XCTAssertEqual(o.getMetadataValue(for: "discount", default: 0.0), 40)
        XCTAssertEqual(o.getMetadataValue(for: "show", default: false), true)
        XCTAssertEqual(o.getMetadataValue(for: "missing", default: "x"), "x")
    }

    func testBase64URL() {
        XCTAssertEqual(String(data: Data(base64URL: "aGVsbG8")!, encoding: .utf8), "hello")
    }

    func testAPromoPeriodTypeNoLongerBreaksCustomerInfo() throws {
        func info(_ periodType: String) throws -> CustomerInfo {
            let json = """
            {"originalAppUserId":"u1","requestDate":1787000000000,"firstSeen":1780000000000,
             "entitlements":{"all":{"pro":{"identifier":"pro","isActive":true,"willRenew":true,"periodType":"\(periodType)","latestPurchaseDate":1786000000000,"originalPurchaseDate":1780000000000,"expirationDate":1817000000000,"store":"app_store","productIdentifier":"pro.week","isSandbox":false,"ownershipType":"PURCHASED"}},"active":{}},
             "subscriptions":{"pro.week":{"productIdentifier":"pro.week","originalTransactionId":"1","status":"active","isActive":true,"willRenew":true,"periodType":"\(periodType)","purchaseDate":1786000000000,"originalPurchaseDate":1780000000000,"expiresDate":1817000000000,"isSandbox":false,"ownershipType":"PURCHASED"}},
             "appAccountToken":""}
            """
            let dec = JSONDecoder()
            dec.dateDecodingStrategy = .millisecondsSince1970
            return try dec.decode(CustomerInfo.self, from: Data(json.utf8))
        }
        XCTAssertEqual(try info("promo").subscriptions["pro.week"]?.periodType, .promo, "a win-back, promotional offer or offer code")
        XCTAssertEqual(try info("promo").entitlements["pro"]?.periodType, .promo)
        XCTAssertEqual(try info("somethingNew").entitlements["pro"]?.periodType, .normal, "an unknown word never fails the whole customer")
        XCTAssertEqual(try info("trial").entitlements["pro"]?.periodType, .trial)
    }
}

final class RemoteConfigTests: XCTestCase {
    func testTypedGetters() throws {
        let json = #"{"params":{"paywall_headline":"Pay once","free_filters":3,"show_lifetime":true,"layout":{"style":"grid","cols":2}},"experiments":{"lifetime_test":"lifetime"},"ttlSeconds":300}"#
        let r = try JSONDecoder().decode(RemoteConfigResponse.self, from: Data(json.utf8))
        let cfg = RemoteConfig(values: r.params, experiments: r.experiments, fetchedAt: Date())
        XCTAssertEqual(cfg.string("paywall_headline"), "Pay once")
        XCTAssertEqual(cfg.int("free_filters"), 3)
        XCTAssertEqual(cfg.bool("show_lifetime"), true)
        XCTAssertEqual(cfg.string("missing", default: "x"), "x")
        XCTAssertEqual((cfg.json("layout") as? [String: Any])?["style"] as? String, "grid")
        struct Layout: Decodable { let style: String; let cols: Int }
        XCTAssertEqual(cfg.decode("layout", as: Layout.self)?.cols, 2)
        XCTAssertEqual(cfg.variant("lifetime_test"), "lifetime")
        XCTAssertTrue(cfg.isIn("lifetime_test", variant: "lifetime"))
        XCTAssertNil(cfg.variant("other"))
        // Round-trips through the cache encoder.
        let data = try JSONEncoder().encode(cfg)
        XCTAssertEqual(try JSONDecoder().decode(RemoteConfig.self, from: data), cfg)
    }
}

final class StorageTests: XCTestCase {
    func testPendingTransactionsRoundTripIsPropertyListSafe() {
        let suite = "horse-tests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let storage = HorseStorage(defaults: defaults, apiKey: "pk_test_1234567890")
        storage.pendingTransactions = ["a", "b", "a"]           // duplicates collapse
        XCTAssertEqual(Set(storage.pendingTransactions), ["a", "b"])
        storage.pendingTransactions = []                         // the exact path that crashed
        XCTAssertEqual(storage.pendingTransactions, [])
        storage.pendingTransactions = (0..<250).map { "jws\($0)" } // capped at 200
        XCTAssertEqual(storage.pendingTransactions.count, 200)
        storage.lastSyncAt = Date(); storage.lastSyncFingerprint = "x"; storage.appUserID = "u"
        XCTAssertNotNil(storage.lastSyncAt)
    }
}

final class OfferingMetadataTests: XCTestCase {
    private func offering(_ json: String) throws -> Offering {
        let values = try JSONDecoder().decode([String: JSONValue].self, from: Data(json.utf8))
        return Offering(identifier: "default", serverDescription: "", metadata: values, availablePackages: [])
    }

    func testTypedCustomFields() throws {
        let o = try offering(#"{"headline":"Go Pro","free_count":3,"show_close":true,"close_count":"2","layout":{"style":"grid","cols":2},"perks":["a","b"]}"#)
        XCTAssertEqual(o.string("headline"), "Go Pro")
        XCTAssertEqual(o.int("free_count"), 3)
        XCTAssertTrue(o.bool("show_close"))
        XCTAssertEqual(o.int("close_count"), 2)            // numeric string coerces
        XCTAssertEqual(o.string("missing", default: "x"), "x")
        XCTAssertEqual(o.int("missing", default: 7), 7)
        XCTAssertFalse(o.bool("missing"))                   // wrong/absent → default
        XCTAssertTrue(o.hasMetadata("layout"))
        XCTAssertEqual((o.json("perks") as? [Any])?.count, 2)
        struct Layout: Decodable { let style: String; let cols: Int }
        XCTAssertEqual(o.decode("layout", as: Layout.self)?.style, "grid")
        struct Fields: Decodable { let headline: String; let free_count: Int }
        XCTAssertEqual(o.decodeMetadata(as: Fields.self)?.free_count, 3)
        XCTAssertEqual(o.getMetadataValue(for: "headline", default: ""), "Go Pro")
    }
}

final class BlockedEntitlementTests: XCTestCase {
    private func info(active: [String: EntitlementInfo], blocked: [String]) -> CustomerInfo {
        CustomerInfo(originalAppUserId: "u", requestDate: Date(), firstSeen: Date(), entitlements: EntitlementInfos(all: active, active: active), activeSubscriptions: [], allPurchasedProductIdentifiers: [], latestExpirationDate: nil, subscriptions: [:], nonSubscriptions: [], managementURL: nil, appAccountToken: "", blockedEntitlements: blocked, isFromServer: true)
    }
    private var pro: EntitlementInfo {
        EntitlementInfo(identifier: "pro", isActive: true, willRenew: true, periodType: .normal, latestPurchaseDate: Date(), originalPurchaseDate: Date(), expirationDate: Date(timeIntervalSinceNow: 86_400), store: .appStore, productIdentifier: "p", isSandbox: false)
    }

    func testBlockedEntitlementIsNotEntitledAndIsNotRestoredLocally() {
        // Server says blocked (and therefore not active) but StoreKit still has the purchase.
        let server = info(active: [:], blocked: ["pro"])
        XCTAssertFalse(server.isEntitled("pro"))
        var local = LocalEntitlements.Snapshot()
        local.entitlements["pro"] = pro
        let merged = LocalEntitlements.merge(server: server, local: local)
        XCTAssertNil(merged.entitlements.active["pro"], "a blocked entitlement must not come back from the device")
        XCTAssertFalse(merged.isEntitled("pro"))
        // Not blocked → the local fallback still unlocks (offline safety net intact).
        let merged2 = LocalEntitlements.merge(server: info(active: [:], blocked: []), local: local)
        XCTAssertEqual(merged2.entitlements.active["pro"]?.isActive, true)
    }

    func testWildcardBlock() {
        let server = info(active: ["pro": pro], blocked: ["*"])
        XCTAssertFalse(server.isEntitled("pro"))
    }
}

final class RestorePolicyTests: XCTestCase {
    private func info(active: [String: EntitlementInfo]) -> CustomerInfo {
        CustomerInfo(originalAppUserId: "u", requestDate: Date(), firstSeen: Date(), entitlements: EntitlementInfos(all: active, active: active), activeSubscriptions: [], allPurchasedProductIdentifiers: [], latestExpirationDate: nil, subscriptions: [:], nonSubscriptions: [], managementURL: nil, appAccountToken: "", blockedEntitlements: [], isFromServer: true)
    }
    private var pro: EntitlementInfo {
        EntitlementInfo(identifier: "pro", isActive: true, willRenew: true, periodType: .normal, latestPurchaseDate: Date(), originalPurchaseDate: Date(), expirationDate: Date(timeIntervalSinceNow: 86_400), store: .appStore, productIdentifier: "p", isSandbox: false)
    }

    func testDefaultPolicyIsOnRestore() {
        let c = Horse.Configuration(apiKey: "pk_x", baseURL: URL(string: "https://example.com")!)
        XCTAssertEqual(c.restorePolicy, .onRestore, "a fresh install must start locked until the user restores")
    }

    func testLocalMergeOnlyDiscoversWhenAutomatic() {
        // The device owns the purchase; the server says this app user id has nothing.
        var local = LocalEntitlements.Snapshot()
        local.entitlements["pro"] = pro
        let server = info(active: [:])
        // merge() itself is the automatic behaviour…
        XCTAssertEqual(LocalEntitlements.merge(server: server, local: local).entitlements.active["pro"]?.isActive, true)
        // …and under .onRestore the SDK simply doesn't call it, so the server answer stands.
        XCTAssertNil(server.entitlements.active["pro"])
        XCTAssertFalse(server.isEntitled("pro"))
    }
}

final class ReplayedPurchaseTests: XCTestCase {
    let start = Date()

    func testFreshInstallDoesNotClaimAReplayedPurchase() {
        // StoreKit replays the subscription the Apple ID owns, bought before this launch.
        let claimed = Horse.shouldClaim(purchaseDate: start.addingTimeInterval(-86_400), productID: "week", ownedProductIDs: [], policy: .onRestore, sessionStart: start)
        XCTAssertFalse(claimed, "a reinstall must stay locked until the user restores")
    }

    func testFreshInstallDoesNotClaimASandboxRenewal() {
        // Weekly sandbox renews every ~3 minutes. purchaseDate is "just now" but the
        // subscription started in a previous install — that is not a new purchase.
        let claimed = Horse.shouldClaim(
            purchaseDate: start.addingTimeInterval(2),
            originalPurchaseDate: start.addingTimeInterval(-86_400),
            productID: "week",
            ownedProductIDs: [],
            policy: .onRestore,
            sessionStart: start
        )
        XCTAssertFalse(claimed, "a sandbox renewal of an unclaimed subscription must not unlock the app")
    }

    func testPurchaseMadeInThisSessionIsClaimed() {
        let claimed = Horse.shouldClaim(purchaseDate: start.addingTimeInterval(5), originalPurchaseDate: start.addingTimeInterval(5), productID: "week", ownedProductIDs: [], policy: .onRestore, sessionStart: start)
        XCTAssertTrue(claimed)
    }

    func testRenewalOfSomethingWeAlreadyOwnIsClaimed() {
        // Renewed while the app was closed → purchase date precedes this launch, but it is ours.
        let claimed = Horse.shouldClaim(purchaseDate: start.addingTimeInterval(-3600), productID: "week", ownedProductIDs: ["week"], policy: .onRestore, sessionStart: start)
        XCTAssertTrue(claimed, "renewals and refunds of an owned product must keep flowing")
    }

    func testMissingDatesAreNotClaimedOnRestore() {
        XCTAssertFalse(Horse.shouldClaim(purchaseDate: nil, originalPurchaseDate: nil, productID: "week", ownedProductIDs: [], policy: .onRestore, sessionStart: start))
    }

    func testAutomaticPolicyClaimsEverything() {
        XCTAssertTrue(Horse.shouldClaim(purchaseDate: start.addingTimeInterval(-86_400), productID: "week", ownedProductIDs: [], policy: .automatic, sessionStart: start))
    }
}
