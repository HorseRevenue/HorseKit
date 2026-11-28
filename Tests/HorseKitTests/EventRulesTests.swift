import XCTest
@testable import HorseKitCore

/// The rules a batch has to follow for the server to keep it (server design §7.10), and the ones
/// that only matter in bad conditions: a full queue, a dead network, a week offline.
final class EventRulesTests: XCTestCase {
    private func calendar(_ tz: String = "Europe/Zurich") -> Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: tz)!
        return c
    }

    // MARK: Names and properties

    func testCustomNamesMatchWhatTheServerKeeps() {
        XCTAssertEqual(EventRules.cleanCustomName("  export_started\n"), "export_started")
        XCTAssertEqual(EventRules.cleanCustomName(String(repeating: "a", count: 48))?.count, 48)
        XCTAssertNil(EventRules.cleanCustomName(String(repeating: "a", count: 49)))
        XCTAssertNil(EventRules.cleanCustomName("Export_Started"), "upper case is refused server-side")
        XCTAssertNil(EventRules.cleanCustomName("export started"))
        XCTAssertNil(EventRules.cleanCustomName("2fast"), "a name starts with a letter")
        XCTAssertNil(EventRules.cleanCustomName("exporté"))
        XCTAssertNil(EventRules.cleanCustomName(""))
        XCTAssertNil(EventRules.cleanCustomName(nil))
    }

    func testPropertiesAreCleanedRatherThanRefused() {
        let props = EventRules.cleanProperties([
            "stems": 4,
            "model": "roformer",
            "ok": true,
            "ratio": 0.5,
            "Bad Key": 1,
            "nested": ["a": 1],
            "empty": "",
            "long": String(repeating: "x", count: 400),
            "nan": Double.nan,
        ])
        XCTAssertEqual(Set(props.keys), ["stems", "model", "ok", "ratio", "long"])
        XCTAssertEqual(props["stems"], .int(4))
        XCTAssertEqual(props["ok"], .bool(true))
        XCTAssertEqual(props["ratio"], .double(0.5))
        if case .string(let s) = props["long"] { XCTAssertEqual(s.count, EventRules.maxPropertyValueLength) } else { XCTFail("long should be a string") }
    }

    func testAtMostTwentyProperties() {
        let many = Dictionary(uniqueKeysWithValues: (0..<40).map { ("key_\($0)", $0 as Any) })
        XCTAssertEqual(EventRules.cleanProperties(many).count, EventRules.maxProperties)
    }

    func testBooleanFromObjectiveCIsNotCountedAsANumber() {
        // A dictionary built in Objective-C (or bridged through `Any`) hands over NSNumber for
        // both 1 and true; sending `true` as the number 1 would quietly change what a funnel
        // filter matches.
        XCTAssertEqual(EventRules.cleanValue(NSNumber(value: true)), .bool(true))
        XCTAssertEqual(EventRules.cleanValue(NSNumber(value: 1)), .int(1), "the number 1 must not arrive as `true`")
        XCTAssertEqual(EventRules.cleanValue(4), .int(4))
        XCTAssertEqual(EventRules.cleanValue(0.5), .double(0.5))
        XCTAssertEqual(EventRules.cleanValue(true), .bool(true))
    }

    func testScreenNamesAllowThePunctuationAppsActuallyUse() {
        XCTAssertEqual(EventRules.cleanScreen("Paywall/Main"), "Paywall/Main")
        XCTAssertEqual(EventRules.cleanScreen(" Home "), "Home")
        XCTAssertNil(EventRules.cleanScreen("Café"))
        XCTAssertNil(EventRules.cleanScreen(String(repeating: "a", count: 65)))
    }

    // MARK: Sessions

    func testASessionSurvivesAGlanceAtAnotherAppButNotAnHour() {
        let now = Date()
        XCTAssertTrue(EventRules.sessionIsAlive(lastActivity: now.addingTimeInterval(-60), now: now))
        XCTAssertTrue(EventRules.sessionIsAlive(lastActivity: now.addingTimeInterval(-29 * 60), now: now))
        XCTAssertFalse(EventRules.sessionIsAlive(lastActivity: now.addingTimeInterval(-31 * 60), now: now))
        XCTAssertFalse(EventRules.sessionIsAlive(lastActivity: nil, now: now))
        // A clock that moved backwards must not resurrect a session for ever.
        XCTAssertFalse(EventRules.sessionIsAlive(lastActivity: now.addingTimeInterval(60), now: now))
    }

    // MARK: First today

    func testFirstTodayIsOncePerKeyPerLocalDay() {
        let cal = calendar()
        let monday = cal.date(from: DateComponents(year: 2026, month: 10, day: 5, hour: 10))!
        var marks: [String: String] = [:]
        var r = EventRules.markFirstToday("$paywall_shown:onboarding", at: monday, calendar: cal, marks: marks)
        XCTAssertTrue(r.first)
        marks = r.marks
        r = EventRules.markFirstToday("$paywall_shown:onboarding", at: monday.addingTimeInterval(3600), calendar: cal, marks: marks)
        XCTAssertFalse(r.first, "the same paywall again today is a view, not a viewer")
        marks = r.marks
        // A different paywall is its own first.
        XCTAssertTrue(EventRules.markFirstToday("$paywall_shown:spring_sale", at: monday, calendar: cal, marks: marks).first)
        // And tomorrow starts again.
        let tuesday = cal.date(byAdding: .day, value: 1, to: monday)!
        XCTAssertTrue(EventRules.markFirstToday("$paywall_shown:onboarding", at: tuesday, calendar: cal, marks: marks).first)
    }

    func testOldMarksAreForgottenAndTheMapIsBounded() {
        let cal = calendar()
        let day = cal.date(from: DateComponents(year: 2026, month: 10, day: 8, hour: 12))!
        var marks = ["stale": "2026-01-01"]
        for i in 0..<400 { marks["key_\(i)"] = EventRules.dayKey(day, calendar: cal) }
        let r = EventRules.markFirstToday("fresh", at: day, calendar: cal, marks: marks)
        XCTAssertNil(r.marks["stale"], "a mark from January tells us nothing about today")
        XCTAssertLessThanOrEqual(r.marks.count, 200, "the map must not grow with every name an app invents")
    }

    // MARK: Batching, trimming, backoff

    func testBatchesAreCutAtFiftyAndWhenTheCustomerChanges() {
        let a = (0..<60).map { event(name: "e\($0)", user: "user_a") }
        let b = (0..<3).map { event(name: "f\($0)", user: "user_b") }
        let batches = EventRules.batches(a + b)
        XCTAssertEqual(batches.map(\.count), [50, 10, 3])
        XCTAssertEqual(batches[2][0].appUserID, "user_b")
    }

    func testAFullQueueDropsTheOldest() {
        let events = (0..<1_010).map { event(name: "e\($0)", user: "u") }
        let trimmed = EventRules.trim(events)
        XCTAssertEqual(trimmed.kept.count, EventRules.maxQueuedEvents)
        XCTAssertEqual(trimmed.dropped, 10)
        XCTAssertEqual(trimmed.kept.first?.name, "e10", "the newest events are the ones being read for")
        XCTAssertEqual(trimmed.kept.last?.name, "e1009")
    }

    func testBackoffGrowsAndStopsGrowing() {
        XCTAssertLessThan(EventRules.retryDelay(attempt: 1), 2)
        XCTAssertGreaterThanOrEqual(EventRules.retryDelay(attempt: 2), 5)
        let long = EventRules.retryDelay(attempt: 99)
        XCTAssertGreaterThanOrEqual(long, 900)
        XCTAssertLessThanOrEqual(long, 900 * 1.25 + 1, "a backoff that keeps doubling never comes back")
        XCTAssertEqual(EventRules.retryDelay(attempt: 0), EventRules.retryDelay(attempt: 1), accuracy: 1)
    }

    func testIDsAreUniqueSortableAndAcceptedByTheServer() {
        let earlier = EventRules.newID(now: Date(timeIntervalSince1970: 1_791_000_000))
        let later = EventRules.newID(now: Date(timeIntervalSince1970: 1_791_000_001))
        XCTAssertLessThan(earlier, later, "ids sort by time, which is what makes a queue readable")
        let ids = Set((0..<500).map { _ in EventRules.newID() })
        XCTAssertEqual(ids.count, 500)
        let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyz0123456789_-")
        for id in ids {
            XCTAssertTrue(id.unicodeScalars.allSatisfy(allowed.contains), "\(id) would be refused as a batch id")
            XCTAssertTrue((8...64).contains(id.count), "\(id) is \(id.count) characters")
        }
    }

    // MARK: The request body

    func testBodyCarriesWhatTheServerNeedsToCorrectAClock() {
        let sentAt = Date(timeIntervalSince1970: 1_791_500_000)
        var e = event(name: "export_started", user: "u1", at: sentAt.addingTimeInterval(-90))
        e.props = ["stems": .int(4)]
        e.sessionId = "s1"
        e.sessionSeq = 7
        e.firstToday = true
        e.entitled = false
        let body = EventRules.body([e], batchId: "batch_1", sentAt: sentAt, installID: "install_1", entitlements: ["pro"], environment: "Sandbox", device: .init(osVersion: "18.5", deviceModel: "iPhone16,2", locale: "de_CH"))

        XCTAssertEqual(body["batchId"] as? String, "batch_1")
        XCTAssertEqual(body["sentAt"] as? Int64, 1_791_500_000_000)
        XCTAssertEqual(body["installId"] as? String, "install_1")
        XCTAssertEqual(body["entitlements"] as? [String], ["pro"])
        XCTAssertEqual((body["device"] as? [String: Any])?["deviceModel"] as? String, "iPhone16,2")
        let events = body["events"] as! [[String: Any]]
        XCTAssertEqual(events.count, 1)
        XCTAssertEqual(events[0]["name"] as? String, "export_started")
        XCTAssertEqual(events[0]["at"] as? Int64, 1_791_499_910_000)
        XCTAssertEqual(events[0]["environment"] as? String, "Sandbox", "the whole batch is stamped at send time")
        XCTAssertEqual(events[0]["sessionSeq"] as? Int, 7)
        XCTAssertEqual(events[0]["firstToday"] as? Bool, true)
        XCTAssertEqual(events[0]["entitled"] as? Bool, false)
        XCTAssertEqual((events[0]["props"] as? [String: Any])?["stems"] as? Int, 4)
        XCTAssertNil(events[0]["screen"], "absent rather than null: the server takes either, and this is smaller")
    }

    // MARK: Screen names from UIKit classes

    func testScreenNamesFromViewControllerClasses() {
        XCTAssertEqual(ScreenReporter.screenName(forClassName: "MyApp.PaywallViewController"), "Paywall")
        XCTAssertEqual(ScreenReporter.screenName(forClassName: "Acme.HomeVC"), "Home")
        XCTAssertEqual(ScreenReporter.screenName(forClassName: "SettingsController"), "Settings")
        XCTAssertEqual(ScreenReporter.screenName(forClassName: "MyApp.Library"), "Library")
        XCTAssertNil(ScreenReporter.screenName(forClassName: "UINavigationController"), "a container is not a screen")
        // A SwiftUI screen arrives as Swift's mangling of UIHostingController<MyApp.SplashView>;
        // the view's own name is the only readable thing in it, and the real run showed what the
        // alternative looks like in a dashboard.
        XCTAssertEqual(ScreenReporter.screenName(forClassName: "_TtGC7SwiftUI19UIHostingControllerV14MusicMastering10SplashView_"), "Splash")
        XCTAssertEqual(ScreenReporter.lastMangledComponent("_TtGC7SwiftUI19UIHostingControllerV14MusicMastering10SplashView_"), "SplashView")
        // Scanning forwards used to land inside a name and take a slice of it: a real dashboard
        // showed "Hom" and "Librar" before this was anchored on the end of the string.
        XCTAssertEqual(ScreenReporter.screenName(forClassName: "_TtGC7SwiftUI19UIHostingControllerV14MusicMastering8HomeView_"), "Home")
        XCTAssertEqual(ScreenReporter.screenName(forClassName: "_TtGC7SwiftUI19UIHostingControllerV14MusicMastering11LibraryView_"), "Library")
        XCTAssertEqual(ScreenReporter.screenName(forClassName: "_TtGC7SwiftUI19UIHostingControllerV8MyModule15SettingsContent_"), "SettingsContent")
        XCTAssertNil(ScreenReporter.lastMangledComponent("_TtGC7SwiftUI19UIHostingControllerV14MusicMastering99TooLong_"), "a length that doesn't match the name is not a name")
        XCTAssertNil(ScreenReporter.screenName(forClassName: "_TtGC7SwiftUI19UIHostingControllerV14MusicMastering7AnyView_"), "a hosting controller of AnyView names nothing")
        XCTAssertNil(ScreenReporter.screenName(forClassName: "_TtC7SwiftUI22SomePrivateThing"), "a mangled name that is not a hosting controller is internals")
        // The readable form, which is what the SDK now asks Swift for.
        XCTAssertEqual(ScreenReporter.screenName(forClassName: "UIHostingController<MusicMastering.HomeContentView>"), "HomeContent")
        XCTAssertEqual(ScreenReporter.screenName(forClassName: "UIHostingController<ModifiedContent<MusicMastering.LibraryView, _PaddingLayout>>"), "Library")
        XCTAssertEqual(ScreenReporter.screenName(forClassName: "MusicMastering.SettingsViewController"), "Settings")
        // A view model is named after its screen, so it still names the screen.
        XCTAssertEqual(ScreenReporter.screenName(forClassName: "UIHostingController<MusicMastering.HomeViewModel>"), "Home")
        XCTAssertEqual(ScreenReporter.firstGenericArgument("MyApp.HomeView, SwiftUI.Padding<Edge>"), "MyApp.HomeView")
        XCTAssertNil(ScreenReporter.screenName(forClassName: "UIHostingController<AnyView>"), "SwiftUI's one controller is every screen and none")
        XCTAssertNil(ScreenReporter.screenName(forClassName: "_UIAlertControllerTextFieldViewController"))
        XCTAssertNil(ScreenReporter.screenName(forClassName: "ViewController"), "the suffix alone leaves nothing to name")
    }

    // MARK: Helpers

    private func event(name: String, user: String, at: Date = Date()) -> HorseEvent {
        HorseEvent(id: EventRules.newID(now: at), name: name, at: at, sessionId: nil, sessionSeq: nil, firstToday: false, screen: nil, previousScreen: nil, offeringId: nil, placement: nil, durationMs: nil, entitled: nil, props: [:], appUserID: user)
    }
}
