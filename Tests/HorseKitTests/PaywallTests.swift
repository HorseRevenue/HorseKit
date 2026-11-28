import XCTest
import StoreKit
@testable import HorseKitCore

final class PaywallRulesTests: XCTestCase {
    private func calendar(_ tz: String) -> Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: tz)!
        return c
    }

    func testIDsAreTrimmedAndChecked() {
        XCTAssertEqual(PaywallTracking.cleanID("  default\n"), "default")
        XCTAssertEqual(PaywallTracking.cleanID("promo_save-50.v2"), "promo_save-50.v2")
        XCTAssertEqual(PaywallTracking.cleanID(String(repeating: "a", count: 64))?.count, 64)
        XCTAssertNil(PaywallTracking.cleanID(String(repeating: "a", count: 65)))
        XCTAssertNil(PaywallTracking.cleanID(nil))
        XCTAssertNil(PaywallTracking.cleanID("   "))
        XCTAssertNil(PaywallTracking.cleanID("on boarding"), "the server refuses anything but A-Z a-z 0-9 _ . -")
        XCTAssertNil(PaywallTracking.cleanID("café"))
        XCTAssertNil(PaywallTracking.cleanID("a/b"))
    }

    func testFirstTodayOncePerOfferingPerLocalDay() {
        let cal = calendar("Europe/Lisbon")
        let morning = Date(timeIntervalSince1970: 1_791_270_000)          // 2026-10-06 08:00 Lisbon
        var seen: [String: String] = [:]
        var r = PaywallTracking.markShown("default", at: morning, calendar: cal, seen: seen); seen = r.seen
        XCTAssertTrue(r.firstToday)
        r = PaywallTracking.markShown("default", at: morning.addingTimeInterval(3600), calendar: cal, seen: seen); seen = r.seen
        XCTAssertFalse(r.firstToday, "the second time today")
        r = PaywallTracking.markShown("promo", at: morning.addingTimeInterval(3600), calendar: cal, seen: seen); seen = r.seen
        XCTAssertTrue(r.firstToday, "per offering")
        r = PaywallTracking.markShown("default", at: morning.addingTimeInterval(86_400), calendar: cal, seen: seen); seen = r.seen
        XCTAssertTrue(r.firstToday, "the next day")
        XCTAssertEqual(seen, ["default": "2026-10-07", "promo": "2026-10-06"])
    }

    func testTheDayIsTheDevicesLocalDay() {
        // 23:30 and 00:30 in Los Angeles are two days there, one day in UTC.
        let late = Date(timeIntervalSince1970: 1_791_354_600)               // 2026-10-06 23:30 PDT = 10-07 06:30 UTC
        let afterMidnight = late.addingTimeInterval(3600)
        let la = calendar("America/Los_Angeles")
        let first = PaywallTracking.markShown("default", at: late, calendar: la, seen: [:])
        XCTAssertEqual(first.seen["default"], "2026-10-06")
        XCTAssertTrue(PaywallTracking.markShown("default", at: afterMidnight, calendar: la, seen: first.seen).firstToday)
        let utc = calendar("UTC")
        let a = PaywallTracking.markShown("default", at: late, calendar: utc, seen: [:])
        XCTAssertFalse(PaywallTracking.markShown("default", at: afterMidnight, calendar: utc, seen: a.seen).firstToday)
    }

    func testTheShownMapKeepsOnlyTheLastFewDays() {
        let cal = calendar("UTC")
        let now = Date(timeIntervalSince1970: 1_791_288_000)                // 2026-10-06 12:00 UTC
        let seen = ["a": "2026-10-06", "b": "2026-10-05", "c": "2026-10-04", "d": "2026-10-03", "e": "2025-01-01", "future": "2026-12-01"]
        let r = PaywallTracking.markShown("new", at: now, calendar: cal, seen: seen)
        XCTAssertEqual(r.seen, ["a": "2026-10-06", "b": "2026-10-05", "c": "2026-10-04", "new": "2026-10-06"])
        // A day stamped in the future (the clock went back) doesn't block today's first.
        XCTAssertTrue(PaywallTracking.markShown("future", at: now, calendar: cal, seen: seen).firstToday)
    }

    func testTheShownMapIsStoredPerApp() {
        let suite = "horse-paywall-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let a = HorseStorage(defaults: defaults, apiKey: "pk_aaaaaaaaaaaaaaaa11111111")
        let b = HorseStorage(defaults: defaults, apiKey: "pk_bbbbbbbbbbbbbbbb22222222")
        XCTAssertEqual(a.paywallShownDays, [:])
        a.paywallShownDays = ["default": "2026-10-06"]
        XCTAssertEqual(a.paywallShownDays, ["default": "2026-10-06"])
        XCTAssertEqual(b.paywallShownDays, [:])
    }

    // MARK: Purchases

    func testAPackageIsCreditedToItsOwnOffering() {
        let now = Date()
        let presented = PresentedPaywall(offeringId: "default", placement: "onboarding", shownAt: now.addingTimeInterval(-7200))
        XCTAssertEqual(PaywallTracking.paywallForPackage(offeringId: "default", presented: presented),
                       PaywallContext(offeringId: "default", placement: "onboarding"),
                       "same offering: the presented paywall's placement, however long ago")
        XCTAssertEqual(PaywallTracking.paywallForPackage(offeringId: "promo", presented: presented),
                       PaywallContext(offeringId: "promo", placement: nil),
                       "another offering: its own id, no placement")
        XCTAssertEqual(PaywallTracking.paywallForPackage(offeringId: "default", presented: nil),
                       PaywallContext(offeringId: "default", placement: nil),
                       "no paywallShown at all: still the offering")
        XCTAssertNil(PaywallTracking.paywallForPackage(offeringId: "", presented: nil))
    }

    func testAProductIsCreditedToAPaywallShownInTheLast30Minutes() {
        let now = Date()
        func shown(_ ago: TimeInterval) -> PresentedPaywall { PresentedPaywall(offeringId: "default", placement: "settings", shownAt: now.addingTimeInterval(-ago)) }
        XCTAssertEqual(PaywallTracking.paywallForProduct(presented: shown(29 * 60), now: now), PaywallContext(offeringId: "default", placement: "settings"))
        XCTAssertNotNil(PaywallTracking.paywallForProduct(presented: shown(30 * 60), now: now))
        XCTAssertNil(PaywallTracking.paywallForProduct(presented: shown(30 * 60 + 1), now: now))
        XCTAssertNil(PaywallTracking.paywallForProduct(presented: nil, now: now))
    }

    // MARK: Wire

    private func json(_ object: [String: Any]) throws -> String {
        String(data: try JSONSerialization.data(withJSONObject: object, options: [.sortedKeys]), encoding: .utf8)!
    }

    func testTransactionsCarryThePaywallOnlyOnAPurchase() throws {
        let pw = PaywallContext(offeringId: "default", placement: "onboarding")
        XCTAssertEqual(try json(HorseAPI.transactionsBody(signed: ["jws"], isRestore: false, paywall: pw)),
                       #"{"isRestore":false,"paywall":{"offeringId":"default","placement":"onboarding"},"signedTransactions":["jws"]}"#)
        XCTAssertEqual(try json(HorseAPI.transactionsBody(signed: ["jws"], isRestore: false, paywall: PaywallContext(offeringId: "default", placement: nil))),
                       #"{"isRestore":false,"paywall":{"offeringId":"default"},"signedTransactions":["jws"]}"#)
        XCTAssertEqual(try json(HorseAPI.transactionsBody(signed: ["jws"], isRestore: false, paywall: nil)),
                       #"{"isRestore":false,"signedTransactions":["jws"]}"#)
        XCTAssertEqual(try json(HorseAPI.transactionsBody(signed: ["jws"], isRestore: true, paywall: pw)),
                       #"{"isRestore":true,"signedTransactions":["jws"]}"#, "a restore never carries a paywall")
    }

    func testPaywallEventsBody() throws {
        let at = Date(timeIntervalSince1970: 1_791_288_000.123_4)
        let events = [
            PaywallEvent(kind: .shown, offeringId: "default", placement: "onboarding", firstToday: true, at: at, appUserID: "u1"),
            PaywallEvent(kind: .closed, offeringId: "default", placement: nil, firstToday: false, at: at.addingTimeInterval(5), appUserID: "u1"),
        ]
        XCTAssertEqual(try json(PaywallTracking.eventsBody(events, environment: "Sandbox")),
                       #"{"events":[{"at":1791288000123,"environment":"Sandbox","firstToday":true,"offeringId":"default","placement":"onboarding","type":"shown"},"#
                       + #"{"at":1791288005123,"environment":"Sandbox","firstToday":false,"offeringId":"default","type":"closed"}]}"#)
    }

    func testBatchesAreOneCustomerAndAtMost50() {
        func e(_ user: String) -> PaywallEvent { PaywallEvent(kind: .shown, offeringId: "o", placement: nil, firstToday: false, at: Date(), appUserID: user) }
        let events = Array(repeating: e("a"), count: 120) + [e("b"), e("b"), e("a")]
        let batches = PaywallTracking.batches(events)
        XCTAssertEqual(batches.map(\.appUserID), ["a", "a", "a", "b", "a"])
        XCTAssertEqual(batches.map(\.events.count), [50, 50, 20, 2, 1])
    }

    // MARK: Environment

    func testEnvironmentFromTheReceipt() {
        let sandbox = URL(fileURLWithPath: "/app/StoreKit/sandboxReceipt")
        let production = URL(fileURLWithPath: "/app/StoreKit/receipt")
        XCTAssertEqual(PaywallTracking.environmentFromReceipt(nil) { _ in true }, "Xcode")
        XCTAssertEqual(PaywallTracking.environmentFromReceipt(sandbox) { _ in false }, "Xcode", "no receipt: an Xcode build")
        XCTAssertEqual(PaywallTracking.environmentFromReceipt(sandbox) { _ in true }, "Sandbox")
        XCTAssertEqual(PaywallTracking.environmentFromReceipt(production) { _ in true }, "Production")
    }

    func testEnvironmentFromTheAppTransaction() throws {
        guard #available(iOS 16.0, macOS 13.0, tvOS 16.0, watchOS 9.0, *) else { throw XCTSkip("AppTransaction needs iOS 16 / macOS 13") }
        XCTAssertEqual(PaywallTracking.environmentName(.production), "Production")
        XCTAssertEqual(PaywallTracking.environmentName(.sandbox), "Sandbox")
        XCTAssertEqual(PaywallTracking.environmentName(.xcode), "Xcode")
    }
}

/// The reporter end to end, with the request replaced by a recorder.
@MainActor
final class PaywallReporterTests: XCTestCase {
    final class Recorder: @unchecked Sendable {
        private let lock = NSLock()
        private var _sent: [(user: String, events: [PaywallEvent], environment: String)] = []
        var sent: [(user: String, events: [PaywallEvent], environment: String)] { lock.lock(); defer { lock.unlock() }; return _sent }
        func record(_ user: String, _ events: [PaywallEvent], _ environment: String) { lock.lock(); _sent.append((user, events, environment)); lock.unlock() }
        private var _lookups = 0
        var lookups: Int { lock.lock(); defer { lock.unlock() }; return _lookups }
        func lookup() { lock.lock(); _lookups += 1; lock.unlock() }
    }

    private var suite = ""
    private var storage: HorseStorage!

    override func setUp() async throws {
        suite = "horse-reporter-\(UUID().uuidString)"
        storage = HorseStorage(defaults: UserDefaults(suiteName: suite)!, apiKey: "pk_test_1234567890")
    }

    override func tearDown() async throws {
        UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite)
    }

    private func reporter(_ recorder: Recorder, failWith error: Error? = nil) -> PaywallReporter {
        PaywallReporter(storage: storage, send: { user, events, environment in
            if let error { throw error }
            recorder.record(user, events, environment)
        }, resolveEnvironment: {
            recorder.lookup()
            return ("Sandbox", true)
        })
    }

    func testShownAndClosedAreSentTogether() async {
        let recorder = Recorder()
        let r = reporter(recorder)
        r.shown(offering: " default ", placement: "onboarding", appUserID: "u1")
        r.shown(offering: "default", placement: "onboarding", appUserID: "u1")
        r.closed(offering: "default", placement: "onboarding", appUserID: "u1")
        XCTAssertNil(r.presented, "closing the presented paywall ends it")
        await r.flush()
        XCTAssertEqual(recorder.sent.count, 1)
        let events = recorder.sent[0].events
        XCTAssertEqual(recorder.sent[0].user, "u1")
        XCTAssertEqual(recorder.sent[0].environment, "Sandbox")
        XCTAssertEqual(events.map(\.kind), [.shown, .shown, .closed])
        XCTAssertEqual(events.map(\.firstToday), [true, false, false])
        XCTAssertEqual(events.map(\.offeringId), ["default", "default", "default"])
        XCTAssertEqual(r.queue, [])
        // The environment is looked up once and kept.
        r.shown(offering: "promo", placement: nil, appUserID: "u1")
        await r.flush()
        XCTAssertEqual(recorder.lookups, 1)
    }

    func testThePresentedPaywallDecidesTheCredit() {
        let r = reporter(Recorder())
        r.shown(offering: "default", placement: "settings", appUserID: "u1")
        XCTAssertEqual(r.contextForProduct(), PaywallContext(offeringId: "default", placement: "settings"))
        XCTAssertNil(r.contextForProduct(now: Date().addingTimeInterval(31 * 60)))
        XCTAssertEqual(r.context(forPackageFrom: "default"), PaywallContext(offeringId: "default", placement: "settings"))
        // Closing another offering leaves it; closing it ends it.
        r.closed(offering: "promo", placement: nil, appUserID: "u1")
        XCTAssertNotNil(r.presented)
        r.closed(offering: "default", placement: nil, appUserID: "u1")
        XCTAssertNil(r.contextForProduct())
        XCTAssertEqual(r.context(forPackageFrom: "default"), PaywallContext(offeringId: "default", placement: nil))
    }

    func testBadIdsAreNotSent() async {
        let recorder = Recorder()
        let r = reporter(recorder)
        r.shown(offering: "", placement: nil, appUserID: "u1")
        r.shown(offering: "has spaces", placement: nil, appUserID: "u1")
        XCTAssertEqual(r.queue, [])
        XCTAssertNil(r.presented)
        r.shown(offering: "default", placement: "bad placement!", appUserID: "u1")
        XCTAssertEqual(r.queue.map(\.placement), [nil], "a bad placement is dropped, the event kept")
        await r.flush()
        XCTAssertEqual(recorder.sent.count, 1)
    }

    func testAFailedSendIsDroppedQuietly() async {
        let recorder = Recorder()
        let r = reporter(recorder, failWith: HorseError.server(status: 404, code: "not_found", message: ""))
        r.shown(offering: "default", placement: nil, appUserID: "u1")
        await r.flush()                                  // must not throw or crash
        XCTAssertEqual(r.queue, [], "fire-and-forget: nothing is kept for a retry")
    }

    func testTheTimerSendsWithoutBeingAsked() async throws {
        let recorder = Recorder()
        let r = reporter(recorder)
        r.shown(offering: "default", placement: nil, appUserID: "u1")
        XCTAssertEqual(recorder.sent.count, 0)
        for _ in 0..<40 where recorder.sent.isEmpty { try await Task.sleep(nanoseconds: 100_000_000) }
        XCTAssertEqual(recorder.sent.count, 1, "sent about 1.5 s after the first event")
    }

    func testFiftyEventsGoAtOnce() async throws {
        let recorder = Recorder()
        let r = reporter(recorder)
        for _ in 0..<50 { r.shown(offering: "default", placement: nil, appUserID: "u1") }
        for _ in 0..<10 where recorder.sent.isEmpty { try await Task.sleep(nanoseconds: 20_000_000) }
        XCTAssertEqual(recorder.sent.first?.events.count, 50, "a full batch doesn't wait for the timer")
    }
}
