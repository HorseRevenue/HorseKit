import XCTest
@testable import HorseKitCore

/// `isEntitled`, `latestCustomerInfo`, `appUserID` and `remoteConfig` are read from any thread
/// (analytics reads two of them off the main actor at launch) while the main actor replaces them.
/// Unguarded, a read that overlaps a write could release the old value twice: an app aborted
/// in `Horse.publish` on its first launch (4 Nov 2026). Run under `--sanitize=thread` to see the
/// race reported every time rather than crashing now and then.
@MainActor
final class ThreadSafetyTests: XCTestCase {
    private final class Flag: @unchecked Sendable {
        private let lock = NSLock()
        private var raised = false
        var isRaised: Bool { lock.withLock { raised } }
        func raise() { lock.withLock { raised = true } }
    }

    func testReadsFromOtherThreadsWhileTheMainActorPublishes() async {
        let defaults = UserDefaults(suiteName: "horse.race.\(UUID().uuidString)")!
        let horse = Horse(configuration: .init(apiKey: "pk_test", baseURL: URL(string: "http://127.0.0.1:9")!,
                                               startPolicy: .onDemand, userDefaults: defaults, analytics: .off))
        let stop = Flag()
        let readers = (0..<4).map { _ in
            Task.detached {
                var reads = 0
                while !stop.isRaised {
                    _ = horse.isEntitled("pro")
                    _ = horse.latestCustomerInfo?.entitlements.active.count
                    _ = horse.appUserID.count
                    _ = horse.remoteConfig.values.count
                    reads += 1
                }
                return reads
            }
        }
        for i in 0..<2_000 {
            horse.publish(Self.info(i))
            if i % 50 == 0 { await Task.yield() }
        }
        stop.raise()
        var reads = 0
        for reader in readers { reads += await reader.value }
        XCTAssertGreaterThan(reads, 0)
        XCTAssertEqual(horse.latestCustomerInfo?.originalAppUserId, "u1999")
        XCTAssertEqual(horse.isEntitled("pro"), true)
    }

    private static func info(_ i: Int) -> CustomerInfo {
        let e = EntitlementInfo(identifier: "pro", isActive: true, willRenew: true, periodType: .normal, latestPurchaseDate: Date(),
                                originalPurchaseDate: Date(), expirationDate: nil, store: .appStore, productIdentifier: "p\(i)",
                                isSandbox: true)
        return CustomerInfo(originalAppUserId: "u\(i)", requestDate: Date(), firstSeen: Date(),
                            entitlements: EntitlementInfos(all: ["pro": e], active: ["pro": e]),
                            activeSubscriptions: ["p\(i)"], allPurchasedProductIdentifiers: ["p\(i)"], latestExpirationDate: nil,
                            subscriptions: [:], nonSubscriptions: [], managementURL: nil, appAccountToken: "", isFromServer: true)
    }
}
