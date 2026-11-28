import XCTest
@testable import HorseKitCore

final class SearchAdsTests: XCTestCase {
    func testDecodesTheServersAnswer() throws {
        let r = try JSONDecoder().decode(SearchAdsTokenResponse.self, from: Data(#"{"status":"pending"}"#.utf8))
        XCTAssertEqual(r.status, "pending")
    }

    func testOnlyAnAnswerFromAppleEndsTheTokenSending() {
        for status in ["attributed", "not_attributed", "sample", "already"] {
            XCTAssertTrue(SearchAdsTokenResponse.isFinal(status), status)
        }
        // The server keeps asking Apple about a pending token; a later launch sends a fresh one.
        for status in ["pending", "invalid", "expired", "something_new"] {
            XCTAssertFalse(SearchAdsTokenResponse.isFinal(status), status)
        }
    }

    func testTheDoneFlagLivesUnderTheAppsKey() {
        let defaults = UserDefaults(suiteName: "SearchAdsTests")!
        defaults.removePersistentDomain(forName: "SearchAdsTests")
        let a = HorseStorage(defaults: defaults, apiKey: "pk_aaaaaaaaaaaaaaaa11111111")
        let b = HorseStorage(defaults: defaults, apiKey: "pk_bbbbbbbbbbbbbbbb22222222")
        XCTAssertFalse(a.searchAdsDone)
        a.searchAdsDone = true
        a.searchAdsAttempts += 1
        XCTAssertTrue(a.searchAdsDone)
        XCTAssertEqual(a.searchAdsAttempts, 1)
        XCTAssertFalse(b.searchAdsDone, "another app in the same suite is not affected")
        XCTAssertEqual(b.searchAdsAttempts, 0)
    }
}
