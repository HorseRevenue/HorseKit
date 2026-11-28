import XCTest
@testable import HorseKitCore

/// The one thing unit tests cannot prove: that a batch this SDK builds is a batch the Horse server
/// accepts. Skipped unless a server is pointed at:
///
///     HORSE_E2E_URL=http://127.0.0.1:8099 HORSE_E2E_KEY=pk_… swift test --filter EndToEndTests
///
/// It drives the public API — the same calls an app makes — and asserts only what the SDK can see
/// (that nothing is left in the queue, which means the server answered 204 to every batch). What
/// the server did with it is checked on the server side.
@MainActor
final class EndToEndTests: XCTestCase {
    private var baseURL: URL?
    private var apiKey: String?
    /// "Xcode" by default, so a run against production cannot move a counter. Set
    /// `HORSE_E2E_ENVIRONMENT=Production` against a local server to exercise the counters too.
    private var environment = "Xcode"

    override func setUp() async throws {
        guard let url = ProcessInfo.processInfo.environment["HORSE_E2E_URL"].flatMap(URL.init(string:)),
              let key = ProcessInfo.processInfo.environment["HORSE_E2E_KEY"]
        else {
            throw XCTSkip("set HORSE_E2E_URL and HORSE_E2E_KEY to run the end-to-end test")
        }
        baseURL = url
        apiKey = key
        environment = ProcessInfo.processInfo.environment["HORSE_E2E_ENVIRONMENT"] ?? "Xcode"
    }

    func testASessionAPaywallFunnelAndACustomEventReachTheServer() async throws {
        let defaults = UserDefaults(suiteName: "horse.e2e.\(UUID().uuidString)")!
        let storage = HorseStorage(defaults: defaults, apiKey: apiKey!)
        let api = HorseAPI(baseURL: baseURL!, apiKey: apiKey!)
        let directory = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("horse-e2e-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        let reporter = EventReporter(
            store: EventStore(apiKey: apiKey!, directory: directory),
            send: { appUserID, body in try await api.postEvents(appUserID, body: body) },
            isPermanent: { error in
                if case let HorseError.server(status, _, _) = error { return status >= 400 && status < 500 }
                return false
            }
        )
        let appUserID = "$TallyAnonymousID:e2e-" + UUID().uuidString.lowercased()
        let recorder = AnalyticsRecorder(
            storage: storage,
            reporter: reporter,
            device: DeviceInfo.analyticsFields,
            context: { AnalyticsRecorder.Context(appUserID: appUserID, entitlements: [], entitled: false) },
            // A simulator or a test run has no App Store receipt, so the SDK would say "Xcode"
            // anyway; saying it explicitly keeps a run against production out of every counter.
            resolveEnvironment: { [environment] in (environment, true) }
        )

        // A launch, a screen, the paywall funnel, and the app's own event.
        await recorder.start()
        recorder.screen("Home")
        recorder.record(EventRules.Name.paywallShown, offeringId: "default", placement: "e2e", markKey: EventRules.Name.paywallShown + ":default")
        recorder.screen("Paywall")
        recorder.record(EventRules.Name.paywallPlanSelected, props: ["product_id": "e2e.yearly"], offeringId: "default", placement: "e2e")
        recorder.record(EventRules.Name.purchaseStarted, props: ["product_id": "e2e.yearly"], offeringId: "default", placement: "e2e")
        recorder.record(EventRules.Name.purchaseSucceeded, props: ["product_id": "e2e.yearly"], offeringId: "default", placement: "e2e")
        recorder.record(EventRules.Name.paywallClosed, offeringId: "default", placement: "e2e", durationMs: 7_400)
        recorder.track("e2e_marker", props: ["install": appUserID, "stems": 4, "ok": true])
        await recorder.flush()

        XCTAssertEqual(reporter.pendingCount, 0, "every batch was accepted; anything left means the server refused one")
        XCTAssertEqual(reporter.droppedSinceLastReport, 0, "nothing was dropped on the way")
        print("E2E install id: \(storage.installID)")
        print("E2E app user id: \(appUserID)")
    }

    /// A batch sent twice must be free the second time: the server remembers the batch id, and
    /// counting a retry twice is the failure mode the whole design is arranged around.
    func testARetriedBatchIsAcceptedAndCountedOnce() async throws {
        let api = HorseAPI(baseURL: baseURL!, apiKey: apiKey!)
        let appUserID = "$TallyAnonymousID:e2e-retry-" + UUID().uuidString.lowercased()
        let event = HorseEvent(
            id: EventRules.newID(),
            name: EventRules.Name.sessionStart,
            at: Date(),
            sessionId: "e2e_retry",
            sessionSeq: 1,
            firstToday: true,
            screen: nil,
            previousScreen: nil,
            offeringId: nil,
            placement: nil,
            durationMs: nil,
            entitled: false,
            props: [:],
            appUserID: appUserID
        )
        let batchId = EventRules.newID()
        let body = EventRules.body([event], batchId: batchId, sentAt: Date(), installID: "e2e-retry", entitlements: [], environment: environment, device: DeviceInfo.analyticsFields)
        try await api.postEvents(appUserID, body: body)
        try await api.postEvents(appUserID, body: body)
        print("E2E retried batch id: \(batchId)")
    }
}
