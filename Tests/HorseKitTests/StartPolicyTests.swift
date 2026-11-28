import XCTest
import Network
@testable import HorseKitCore

/// `startPolicy` decides whether the SDK reaches the network on its own. An app that has
/// told App Review it makes no requests outside one screen needs that promise kept, so the
/// test counts real connections to a listener instead of trusting the code path.
@MainActor
final class StartPolicyTests: XCTestCase {
    /// Accepts connections on a free port and counts them.
    private final class Counter: @unchecked Sendable {
        private let listener: NWListener
        private let lock = NSLock()
        private var count = 0
        var port: UInt16 { listener.port?.rawValue ?? 0 }
        var connections: Int { lock.withLock { count } }

        init() throws {
            listener = try NWListener(using: .tcp)
            listener.newConnectionHandler = { [weak self] connection in
                self?.lock.withLock { self?.count += 1 }
                connection.cancel()
            }
            listener.start(queue: .global())
            // The port is assigned asynchronously; wait for it before handing out a URL.
            let deadline = Date().addingTimeInterval(2)
            while listener.port == nil || listener.port?.rawValue == 0, Date() < deadline { usleep(10_000) }
        }

        deinit { listener.cancel() }
    }

    private func horse(_ policy: Horse.StartPolicy, port: UInt16) -> Horse {
        let defaults = UserDefaults(suiteName: "horse.start.\(UUID().uuidString)")!
        return Horse(configuration: .init(apiKey: "pk_test", baseURL: URL(string: "http://127.0.0.1:\(port)")!,
                                          startPolicy: policy, userDefaults: defaults, analytics: .off))
    }

    func testOnDemandReachesTheNetworkOnlyWhenTheAppAsks() async throws {
        let counter = try Counter()
        try XCTSkipIf(counter.port == 0, "no port")
        let horse = horse(.onDemand, port: counter.port)
        horse.start()
        try await Task.sleep(for: .milliseconds(600))
        XCTAssertEqual(counter.connections, 0, "onDemand fetched something at start")

        _ = await horse.fetchRemoteConfig(force: true)
        XCTAssertGreaterThan(counter.connections, 0, "an explicit call must still reach the server")
    }

    func testAutomaticFetchesAtStartAsItAlwaysHas() async throws {
        let counter = try Counter()
        try XCTSkipIf(counter.port == 0, "no port")
        let horse = horse(.automatic, port: counter.port)
        horse.start()
        try await Task.sleep(for: .milliseconds(600))
        XCTAssertGreaterThan(counter.connections, 0, "automatic must keep fetching at start")
    }

    func testTheDefaultIsAutomatic() {
        XCTAssertEqual(Horse.Configuration(apiKey: "pk", baseURL: URL(string: "https://example.com")!).startPolicy, .automatic)
    }

    /// A renewal can arrive at any moment — in a kids app, while a child is playing. Under
    /// `.onDemand` it must be queued, not posted, and go out with the next call the app makes.
    func testARenewalArrivingUnderOnDemandIsQueuedUntilTheAppAsks() async throws {
        let counter = try Counter()
        try XCTSkipIf(counter.port == 0, "no port")
        let defaults = UserDefaults(suiteName: "horse.start.\(UUID().uuidString)")!
        let horse = Horse(configuration: .init(apiKey: "pk_test", baseURL: URL(string: "http://127.0.0.1:\(counter.port)")!,
                                               startPolicy: .onDemand, userDefaults: defaults, analytics: .off))
        horse.start()
        let storage = HorseStorage(defaults: defaults, apiKey: "pk_test")
        storage.pendingTransactions = ["jws-from-a-renewal"]
        try await Task.sleep(for: .milliseconds(300))
        XCTAssertEqual(counter.connections, 0, "a queued transaction must not leave on its own")

        _ = await horse.fetchRemoteConfig(force: true)
        XCTAssertGreaterThan(counter.connections, 0, "the app's own call must flush the queue")
    }
}
