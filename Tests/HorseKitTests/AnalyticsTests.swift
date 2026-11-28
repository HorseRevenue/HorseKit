import XCTest
@testable import HorseKitCore

/// The queue and the session machine, in the conditions that matter: a dead network, a server that
/// refuses a batch, an app that was killed, and a user who comes back half an hour later.
@MainActor
final class AnalyticsTests: XCTestCase {
    private var directory: URL!
    private var defaults: UserDefaults!
    private var storage: HorseStorage!
    /// Bodies the reporter sent, in order.
    private var sent: [[String: Any]] = []
    private var failure: Error?

    override func setUp() async throws {
        directory = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("horse-events-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defaults = UserDefaults(suiteName: "horse.tests.\(UUID().uuidString)")!
        storage = HorseStorage(defaults: defaults, apiKey: "pk_testtesttest")
        sent = []
        failure = nil
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: directory)
    }

    private func makeReporter() -> EventReporter {
        let store = EventStore(apiKey: "pk_testtesttest", directory: directory)
        return EventReporter(
            store: store,
            send: { [weak self] _, body in
                if let failure = await MainActor.run(body: { self?.failure }) { throw failure }
                await MainActor.run { self?.sent.append(body) }
            },
            isPermanent: { error in
                if case let HorseError.server(status, _, _) = error { return status >= 400 && status < 500 }
                return false
            }
        )
    }

    private func makeRecorder(reporter: EventReporter, now: @escaping () -> Date) -> AnalyticsRecorder {
        AnalyticsRecorder(
            storage: storage,
            reporter: reporter,
            device: .init(osVersion: "18.5", deviceModel: "iPhone16,2", locale: "de_CH"),
            context: { AnalyticsRecorder.Context(appUserID: "user_1", entitlements: ["pro"], entitled: true) },
            now: now,
            resolveEnvironment: { ("Production", true) }
        )
    }

    /// Event names out of every batch sent so far.
    private var sentNames: [String] {
        sent.flatMap { ($0["events"] as? [[String: Any]] ?? []).compactMap { $0["name"] as? String } }
    }

    // MARK: Launch and sessions

    func testAFirstLaunchOpensAnInstallAndASession() async {
        let reporter = makeReporter()
        let recorder = makeRecorder(reporter: reporter, now: { Date() })
        await recorder.start()
        await recorder.flush()

        // The session comes first: every event belongs to one, so an install's very first event
        // opening the session is the right order, not an artifact.
        XCTAssertEqual(sentNames, ["$session_start", "$first_open", "$app_open"])
        let first = (sent[0]["events"] as! [[String: Any]])[0]
        XCTAssertEqual(first["firstToday"] as? Bool, true)
        XCTAssertEqual(sent[0]["installId"] as? String, storage.installID)
        XCTAssertEqual(sent[0]["entitlements"] as? [String], ["pro"])
        XCTAssertEqual(first["entitled"] as? Bool, true)
    }

    /// An app's own first event can come before `start()` has finished asking StoreKit for the
    /// environment; the install's first open is still the first thing it reports.
    func testTheFirstOpenComesBeforeTheAppsOwnFirstEvent() async {
        let recorder = makeRecorder(reporter: makeReporter(), now: { Date() })
        recorder.noteLaunch()
        recorder.track("onboarding_started")
        await recorder.start()
        await recorder.flush()
        XCTAssertEqual(sentNames, ["$session_start", "$first_open", "onboarding_started", "$app_open"])
    }

    func testASecondLaunchOfTheSameVersionIsNotAFirstOpen() async {
        storage.lastRunVersion = DeviceInfo.appVersion
        let recorder = makeRecorder(reporter: makeReporter(), now: { Date() })
        await recorder.start()
        await recorder.flush()
        XCTAssertFalse(sentNames.contains("$first_open"))
        XCTAssertEqual(sentNames, ["$session_start", "$app_open"])
    }

    func testAnUpdateIsReportedWithBothVersions() async {
        storage.lastRunVersion = "1.0.0"
        let recorder = makeRecorder(reporter: makeReporter(), now: { Date() })
        await recorder.start()
        await recorder.flush()
        XCTAssertEqual(sentNames, ["$session_start", "$app_update", "$app_open"])
        let update = sent.flatMap { ($0["events"] as? [[String: Any]] ?? []) }.first { $0["name"] as? String == "$app_update" }
        let props = update?["props"] as? [String: Any]
        XCTAssertEqual(props?["from"] as? String, "1.0.0")
        XCTAssertEqual(storage.lastRunVersion, DeviceInfo.appVersion)
    }

    func testComingBackWithinHalfAnHourContinuesTheSameSession() async {
        var now = Date()
        let recorder = makeRecorder(reporter: makeReporter(), now: { now })
        await recorder.start()
        await recorder.appDidEnterBackground()
        now = now.addingTimeInterval(20 * 60)
        recorder.appWillEnterForeground()
        await recorder.flush()

        XCTAssertEqual(sentNames.filter { $0 == "$session_start" }.count, 1, "20 minutes away is the same session")
        XCTAssertFalse(sentNames.contains("$session_end"))
        let ids = Set(sent.flatMap { ($0["events"] as? [[String: Any]] ?? []).compactMap { $0["sessionId"] as? String } })
        XCTAssertEqual(ids.count, 1)
    }

    func testComingBackAfterHalfAnHourEndsTheOldSessionWithItsLength() async {
        var now = Date(timeIntervalSince1970: 1_791_500_000)
        let recorder = makeRecorder(reporter: makeReporter(), now: { now })
        await recorder.start()
        // Two minutes of use, then away for an hour.
        now = now.addingTimeInterval(120)
        recorder.record("$app_open")
        await recorder.appDidEnterBackground()
        now = now.addingTimeInterval(60 * 60)
        recorder.appWillEnterForeground()
        await recorder.flush()

        XCTAssertEqual(sentNames.filter { $0 == "$session_start" }.count, 2)
        let ended = sent.flatMap { ($0["events"] as? [[String: Any]] ?? []) }.first { $0["name"] as? String == "$session_end" }
        XCTAssertNotNil(ended, "the old session has to be closed, or its length is never known")
        // Two minutes, measured to the last thing the user did — not to the moment they returned.
        XCTAssertEqual(ended?["durationMs"] as? Int, 120_000)
        let sessions = Set(sent.flatMap { ($0["events"] as? [[String: Any]] ?? []).compactMap { $0["sessionId"] as? String } })
        XCTAssertEqual(sessions.count, 2)
    }

    func testForegroundingWithoutHavingLeftIsNotAnAppOpen() async {
        // A scene-based app posts willEnterForeground during launch as well, which reported
        // $app_open (and a resumed session) twice at every start.
        let recorder = makeRecorder(reporter: makeReporter(), now: { Date() })
        await recorder.start()
        recorder.appWillEnterForeground()
        await recorder.flush()
        XCTAssertEqual(sentNames.filter { $0 == "$app_open" }.count, 1)
    }

    func testASessionTheAppNeverClosedIsClosedAtItsLastEventOnTheNextLaunch() async {
        // The app was used for 5 minutes and killed: no $session_end was ever sent.
        let killedAt = Date(timeIntervalSince1970: 1_791_000_000)
        storage.lastRunVersion = DeviceInfo.appVersion
        storage.sessionID = "old_session"
        storage.sessionSeq = 9
        storage.sessionStartedAt = killedAt.addingTimeInterval(-300)
        storage.sessionLastActivityAt = killedAt

        let recorder = makeRecorder(reporter: makeReporter(), now: { killedAt.addingTimeInterval(86_400) })
        await recorder.start()
        await recorder.flush()

        let events = sent.flatMap { ($0["events"] as? [[String: Any]] ?? []) }
        let ended = events.first { $0["name"] as? String == "$session_end" }
        XCTAssertEqual(ended?["sessionId"] as? String, "old_session")
        XCTAssertEqual(ended?["sessionSeq"] as? Int, 9, "the closed session's last number, not the new session's first")
        XCTAssertEqual(ended?["durationMs"] as? Int, 300_000, "the length it had when last seen; a day of being killed adds nothing")
        XCTAssertEqual(ended?["at"] as? Int64, Int64(killedAt.timeIntervalSince1970 * 1000), "dated when it happened, not when we noticed")
    }

    // MARK: track / screen

    func testTrackRefusesWhatTheServerWouldDrop() async {
        let recorder = makeRecorder(reporter: makeReporter(), now: { Date() })
        await recorder.start()
        recorder.track("$session_start")
        recorder.track("Export Started")
        recorder.track("user_8f3a1c", props: ["stems": 4])
        recorder.track("export_started", props: ["stems": 4])
        await recorder.flush()

        XCTAssertEqual(sentNames.filter { !$0.hasPrefix("$") }, ["user_8f3a1c", "export_started"], "a legal name is sent whatever it means; a reserved or malformed one never leaves the device")
        XCTAssertEqual(sentNames.filter { $0 == "$session_start" }.count, 1, "only the SDK's own")
    }

    func testScreensCarryWhereTheUserCameFromAndDoNotRepeat() async {
        let recorder = makeRecorder(reporter: makeReporter(), now: { Date() })
        await recorder.start()
        recorder.screen("Home")
        recorder.screen("Home")
        recorder.screen("Paywall")
        await recorder.flush()

        let screens = sent.flatMap { ($0["events"] as? [[String: Any]] ?? []) }.filter { $0["name"] as? String == "$screen_view" }
        XCTAssertEqual(screens.compactMap { $0["screen"] as? String }, ["Home", "Paywall"])
        XCTAssertEqual(screens[1]["previousScreen"] as? String, "Home")
        XCTAssertEqual(screens[0]["firstToday"] as? Bool, true)
    }

    func testAHostedViewIsTheSameScreenAsItsController() async {
        // UIKit apps wrapping SwiftUI report both: HomeViewController, then HomeContentView, in
        // the same breath. One screen.
        var now = Date()
        let recorder = makeRecorder(reporter: makeReporter(), now: { now })
        await recorder.start()
        recorder.screen("Home")
        now = now.addingTimeInterval(0.2)
        recorder.screen("HomeContent")
        now = now.addingTimeInterval(0.1)
        recorder.screen("HomeContentInner")
        await recorder.flush()

        let screens = sent.flatMap { ($0["events"] as? [[String: Any]] ?? []) }.filter { $0["name"] as? String == "$screen_view" }
        XCTAssertEqual(screens.compactMap { $0["screen"] as? String }, ["Home"], "the controller names the screen")
    }

    func testAGenuineNavigationIsNotFoldedAway() async {
        var now = Date()
        let recorder = makeRecorder(reporter: makeReporter(), now: { now })
        await recorder.start()
        recorder.screen("Home")
        // A different screen, however quickly it arrives.
        now = now.addingTimeInterval(0.2)
        recorder.screen("Library")
        // And the same pattern after the window is two screens, not one.
        now = now.addingTimeInterval(5)
        recorder.screen("LibraryDetail")
        await recorder.flush()

        let screens = sent.flatMap { ($0["events"] as? [[String: Any]] ?? []) }.filter { $0["name"] as? String == "$screen_view" }
        XCTAssertEqual(screens.compactMap { $0["screen"] as? String }, ["Home", "Library", "LibraryDetail"])
    }

    func testEventsAfterAScreenCarryIt() async {
        let recorder = makeRecorder(reporter: makeReporter(), now: { Date() })
        await recorder.start()
        recorder.screen("Paywall")
        recorder.track("export_started")
        await recorder.flush()
        let event = sent.flatMap { ($0["events"] as? [[String: Any]] ?? []) }.first { $0["name"] as? String == "export_started" }
        XCTAssertEqual(event?["screen"] as? String, "Paywall", "an event's screen is where it happened")
    }

    // MARK: The queue

    func testFiftyEventsGoAtOnceWithoutWaitingForTheTimer() async {
        let reporter = makeReporter()
        let recorder = makeRecorder(reporter: reporter, now: { Date() })
        await recorder.start()
        for i in 0..<47 { recorder.track("event_\(i)") }
        // 3 from start() + 47 = 50: the batch is full and goes on its own.
        try? await Task.sleep(nanoseconds: 200_000_000)
        XCTAssertEqual(sent.count, 1)
        XCTAssertEqual((sent[0]["events"] as? [[String: Any]])?.count, 50)
    }

    func testOfflineKeepsEventsAndSendsThemWhenTheNetworkComesBack() async {
        let reporter = makeReporter()
        let recorder = makeRecorder(reporter: reporter, now: { Date() })
        failure = HorseError.network(underlying: "offline")
        await recorder.start()
        recorder.track("export_started")
        await recorder.flush()
        XCTAssertTrue(sent.isEmpty)
        XCTAssertEqual(reporter.pendingCount, 4, "nothing is thrown away because the network is down")

        failure = nil
        await recorder.flush()
        XCTAssertEqual(sentNames, ["$session_start", "$first_open", "$app_open", "export_started"])
        XCTAssertEqual(reporter.pendingCount, 0)
    }

    func testAQueueSurvivesTheAppBeingKilled() async {
        let first = makeReporter()
        let recorder = makeRecorder(reporter: first, now: { Date() })
        failure = HorseError.network(underlying: "offline")
        await recorder.start()
        recorder.track("export_started")
        await recorder.flush()
        // Let the asynchronous persist land before the "app" dies.
        try? await Task.sleep(nanoseconds: 300_000_000)

        // A new launch: a new reporter over the same directory.
        failure = nil
        let second = makeReporter()
        await second.loadPersisted()
        XCTAssertEqual(second.pendingCount, 4, "the file is the whole point: a kill must not lose events")
        await second.flush()
        XCTAssertEqual(sentNames.last, "export_started")
    }

    func testABatchTheServerRefusesIsDroppedRatherThanRetriedForEver() async {
        let reporter = makeReporter()
        let recorder = makeRecorder(reporter: reporter, now: { Date() })
        failure = HorseError.server(status: 400, code: "invalid_body", message: "nope")
        await recorder.start()
        await recorder.flush()

        XCTAssertEqual(reporter.pendingCount, 0, "a 400 will be a 400 for ever")
        XCTAssertEqual(reporter.droppedSinceLastReport, 3)

        // And the next launch admits the gap rather than hiding it.
        failure = nil
        let next = makeRecorder(reporter: reporter, now: { Date() })
        await next.start()
        await next.flush()
        let dropped = sent.flatMap { ($0["events"] as? [[String: Any]] ?? []) }.first { $0["name"] as? String == "$events_dropped" }
        XCTAssertEqual((dropped?["props"] as? [String: Any])?["count"] as? Int, 3)
    }

    func testAFullQueueDropsTheOldestAndSaysSo() async {
        let reporter = makeReporter()
        let recorder = makeRecorder(reporter: reporter, now: { Date() })
        failure = HorseError.network(underlying: "offline")
        await recorder.start()
        for i in 0..<1_100 { recorder.track("event_\(i % 50)") }
        XCTAssertEqual(reporter.pendingCount, EventRules.maxQueuedEvents)
        XCTAssertGreaterThan(reporter.droppedSinceLastReport, 0)
    }
}
