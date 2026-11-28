import XCTest
import SwiftUI
@_spi(HorseKitUI) @testable import HorseKitCore
@testable import HorseKitUI

/// What the app hears when someone buys on a paywall, and how it picks the paywall's offering.
@MainActor
final class PaywallPurchaseTests: XCTestCase {
    private final class Heard { var plain = 0; var purchases: [PaywallPurchase] = [] }

    private let info = CustomerInfo(originalAppUserId: "u", requestDate: Date(), firstSeen: Date(), entitlements: EntitlementInfos(all: [:], active: [:]), activeSubscriptions: [], allPurchasedProductIdentifiers: [], latestExpirationDate: nil, subscriptions: [:], nonSubscriptions: [], managementURL: nil, appAccountToken: "", isFromServer: true)

    private func package(_ id: String, intro: PaywallIntroOffer?, eligible: Bool, kind: PaywallProductInfo.Kind = .subscription) -> PaywallPackage {
        PaywallPackage(id: id, product: PaywallProductInfo(id: "app." + id, kind: kind, price: 40, period: kind == .subscription ? .init(.year) : nil, intro: intro, isEligibleForIntro: eligible))
    }

    func testTheAppHearsWhatWasBoughtAndWhetherAnOfferStarted() throws {
        let design = try JSONDecoder().decode(PaywallDesign.self, from: Data(#"{"footer":[{"id":"c","type":"cta","text":{"default":"c"}}]}"#.utf8))
        let trial = package("$rc_annual", intro: .init(kind: .freeTrial, period: .init(.day, 3)), eligible: true)
        let intro = package("$rc_weekly", intro: .init(kind: .payAsYouGo, period: .init(.week), price: 1), eligible: true)
        let used = package("$rc_annual", intro: .init(kind: .freeTrial, period: .init(.day, 3)), eligible: false)
        let lifetime = package("$rc_lifetime", intro: nil, eligible: true, kind: .nonConsumable)
        let model = PaywallModel(paywall: Paywall(offeringId: "default", design: design), packages: [trial, intro, lifetime], placement: "theme", live: false)
        let heard = Heard()
        model.handlers.purchaseCompleted = { _ in heard.plain += 1 }
        model.handlers.purchased = { heard.purchases.append($0) }

        for p in [trial, intro, used, lifetime] { model.reportPurchase(info, package: p) }

        XCTAssertEqual(heard.plain, 4, "the 1.5 handler still hears every purchase")
        XCTAssertEqual(heard.purchases.map(\.packageId), ["$rc_annual", "$rc_weekly", "$rc_annual", "$rc_lifetime"])
        XCTAssertEqual(heard.purchases.map(\.placement), ["theme", "theme", "theme", "theme"])
        XCTAssertEqual(heard.purchases.map(\.startedFreeTrial), [true, false, false, false])
        XCTAssertEqual(heard.purchases.map(\.startedIntroOffer), [false, true, false, false])
        XCTAssertEqual(heard.purchases[1].product.id, "app.$rc_weekly")
    }

    func testBothPurchaseHandlersCompileTheWayAppsWriteThem() {
        // Written for 1.5: still the CustomerInfo handler, not an ambiguity.
        _ = Text("x").onPurchaseCompleted { _ in }
        _ = Text("x").onPurchaseCompleted { info in _ = info.entitlements }
        // The new one, by naming its type.
        _ = Text("x").onPurchaseCompleted { (purchase: PaywallPurchase) in _ = purchase.startedFreeTrial }
    }

    func testAnEmptyOfferingIdIsThePlacementsOffering() {
        if case .offeringID(let id) = PaywallView.source("summer", "theme") { XCTAssertEqual(id, "summer") } else { XCTFail("an id names its offering") }
        if case .placement(let p) = PaywallView.source("", "theme") { XCTAssertEqual(p, "theme") } else { XCTFail("empty: the placement's offering") }
        if case .current = PaywallView.source("", nil) {} else { XCTFail("empty and no placement: the current offering") }
    }
}
