import XCTest
import StoreKit
@_spi(HorseKitUI) @testable import HorseKitCore
@testable import HorseKitUI

/// Win-back offers: what a paywall says to someone who can redeem one and to everyone else, which
/// one StoreKit's answer picks, and how a paywall buys it.
@MainActor
final class WinBackTests: XCTestCase {
    private let en = Locale(identifier: "en_US")
    private let de = Locale(identifier: "de_DE")

    /// A weekly plan at $9.99, or $19.99 up front for a year to come back.
    private let comeBack = PaywallWinBackOffer(id: "pro.comeback.week", kind: .payUpFront, period: .init(.year), price: Decimal(string: "19.99")!)
    private func weekly(winBack: PaywallWinBackOffer?, eligible: Bool, intro: PaywallIntroOffer? = nil) -> PaywallProductInfo {
        .init(id: "pro.week", price: Decimal(string: "9.99")!, period: .init(.week), intro: intro, displayName: "Weekly", winBack: winBack, isEligibleForWinBack: eligible)
    }
    private func render(_ t: String, _ p: PaywallProductInfo?, locale: Locale? = nil) -> String {
        PaywallTemplate.render(t, PaywallTextContext(product: p, locale: locale ?? en, appName: "Acme"))
    }

    // MARK: Words

    func testSomeoneWhoCanRedeemItIsOfferedItInTheirCurrencyAndLanguage() {
        let p = weekly(winBack: comeBack, eligible: true)
        XCTAssertEqual(p.offer, .winBack)
        XCTAssertEqual(p.redeemableWinBack, comeBack)
        XCTAssertEqual(render("Come back: {{winback_price}} for {{winback_length}}", p), "Come back: $19.99 for 1 year")
        XCTAssertEqual(render("{{winback_price}} per {{winback_period}}", p), "$19.99 per year")
        XCTAssertEqual(render("just {{winback_price_per_week}} a week, not {{price}}", p), "just $0.38 a week, not $9.99", "19.99 ÷ 52")
        XCTAssertEqual(render("{{winback_length}}", p, locale: de), "1 Jahr")
        XCTAssertEqual(render("{{winback_period}}", p, locale: de), "Jahr")
        let euro = PaywallProductInfo(id: "w", price: Decimal(string: "9.99")!, currencyCode: "EUR", priceLocale: de, period: .init(.week), winBack: .init(id: "b", kind: .payUpFront, period: .init(.year), price: Decimal(string: "22.99")!))
        XCTAssertEqual(render("{{winback_price}}", euro), "22,99\u{00A0}€")
        var storeKit = comeBack
        storeKit.displayPrice = "19,99 $ US"
        XCTAssertEqual(render("{{winback_price}}", weekly(winBack: storeKit, eligible: true)), "19,99 $ US", "StoreKit's own string wins")
    }

    func testPayAsYouGoAndFreeOffers() {
        let halfPrice = weekly(winBack: .init(id: "half", kind: .payAsYouGo, period: .init(.week), periodCount: 4, price: Decimal(string: "4.99")!), eligible: true)
        XCTAssertEqual(render("{{winback_price}} per {{winback_period}} for {{winback_length}}", halfPrice), "$4.99 per week for 4 weeks")
        XCTAssertEqual(render("{{winback_price_per_week}}", halfPrice), "$4.99")
        let freeMonth = weekly(winBack: .init(id: "free", kind: .freeTrial, period: .init(.month)), eligible: true)
        XCTAssertEqual(freeMonth.offer, .winBack, "a free win-back is a win-back, not the intro's trial")
        XCTAssertEqual(render("{{winback_length}} free", freeMonth), "1 month free")
        XCTAssertEqual(render("{{winback_price}}", freeMonth), "", "a free offer has no price, like a free trial")
        XCTAssertEqual(render("{{winback_price_per_week}}", freeMonth), "$0.00")
    }

    func testEveryoneElseSeesThePlainPriceAndNoWinBackWords() {
        let notEligible = weekly(winBack: comeBack, eligible: false)
        XCTAssertEqual(notEligible.offer, .none)
        XCTAssertNil(notEligible.redeemableWinBack)
        for v in ["winback_price", "winback_length", "winback_period", "winback_price_per_week"] {
            XCTAssertEqual(render("{{\(v)}}", notEligible), "", "\(v) says nothing to someone who can't redeem the offer")
            XCTAssertEqual(PaywallTemplate.value(v, PaywallTextContext(product: nil, locale: en)), "", "known, even with nothing selected")
        }
        XCTAssertEqual(render("{{price}} per {{period}}", notEligible), "$9.99 per week")
        let lifetime = PaywallProductInfo(id: "life", kind: .nonConsumable, price: 59.99, winBack: comeBack)
        XCTAssertEqual(lifetime.offer, .none, "only a subscription can be won back")
    }

    func testAWinBackComesBeforeTheIntroOfferItWillBeBoughtInstead() {
        let trial = PaywallIntroOffer(kind: .freeTrial, period: .init(.day, 3))
        XCTAssertEqual(weekly(winBack: comeBack, eligible: true, intro: trial).offer, .winBack)
        XCTAssertEqual(weekly(winBack: comeBack, eligible: false, intro: trial).offer, .trial, "not eligible: the intro offer as before")
    }

    /// What `PaywallView` builds below iOS 18, or for a design that doesn't sell win-backs: a
    /// product with no win-back offer. Everything reads as it did in 1.7.
    func testWithoutAWinBackOfferNothingChanges() {
        let yearly = PaywallProductInfo(id: "app.year", price: Decimal(string: "39.99")!, period: .init(.year), intro: .init(kind: .freeTrial, period: .init(.day, 3)))
        XCTAssertNil(yearly.winBack)
        XCTAssertEqual(yearly.offer, .trial)
        let v = PaywallBlock.Variants(default: "cta", trial: "cta.trial", winBack: "cta.back")
        XCTAssertEqual(PaywallTemplate.variant(v, for: yearly), "cta.trial")
        XCTAssertFalse(PaywallTemplate.shows(.winBack, for: yearly))
        XCTAssertEqual(render("{{winback_price}}{{winback_length}}", yearly), "")
    }

    func testVariantsAndConditions() {
        let back = weekly(winBack: comeBack, eligible: true)
        let v = PaywallBlock.Variants(default: "cta", trial: "cta.trial", intro: "cta.intro", lifetime: "cta.life", winBack: "cta.back")
        XCTAssertEqual(PaywallTemplate.variant(v, for: back), "cta.back")
        XCTAssertEqual(PaywallTemplate.variant(.init(default: "cta", trial: "cta.trial"), for: back), "cta", "no win-back text: the default, never the trial's")
        XCTAssertEqual(PaywallTemplate.variant(v, for: weekly(winBack: comeBack, eligible: false)), "cta")
        XCTAssertTrue(PaywallTemplate.shows(.winBack, for: back))
        XCTAssertTrue(PaywallTemplate.shows(.noTrial, for: back))
        XCTAssertFalse(PaywallTemplate.shows(.trial, for: back))
        XCTAssertFalse(PaywallTemplate.shows(.intro, for: back))
        XCTAssertFalse(PaywallTemplate.shows(.winBack, for: weekly(winBack: comeBack, eligible: false)))
        XCTAssertFalse(PaywallTemplate.shows(.winBack, for: nil))
    }

    // MARK: The design

    static let design = """
    {"behavior":{"winBackOffers":true},
     "content":[{"id":"back","type":"text","text":"back.title","showIf":"winBack"}],
     "footer":[
       {"id":"plans","type":"plans","labels":{"title":"plan.title","price":"plan.price","priceCaption":"plan.caption","winBack":{"price":"plan.back.price","badge":"plan.back.badge"}},
        "overrides":{"$rc_weekly":{"winBack":{"priceCaption":"weekly.back.caption"}}}},
       {"id":"cta","type":"cta","text":{"default":"cta","winBack":"cta.back"},"subtitle":{"default":"cta.sub","winBack":"cta.sub.back"}}
     ],
     "strings":{"back.title":"Welcome back","plan.title":"{{product_name}}","plan.price":"{{price}}","plan.caption":"per {{period}}",
                "plan.back.price":"{{winback_price}}","plan.back.badge":"COME BACK","weekly.back.caption":"for {{winback_length}}, then {{price}} per {{period}}",
                "cta":"Continue","cta.back":"Come back for {{winback_price}}","cta.sub":"Cancel anytime.","cta.sub.back":"{{winback_length}} for {{winback_price}}"}}
    """

    /// `GET /v1/paywalls/default` for HorseKit 1.8, as the server's `sdkPaywall` wrote it for the
    /// starter design selling a win-back (Tally `server/src/core/paywallDesign.ts`, 2026-10-27).
    static let serversWinBack = #"""
{"offeringId":"default","version":4,"locale":"en","design":{"schemaVersion":1,"theme":{"appearance":"light","colors":{"background":"#FFFFFF","text":"#111111","secondaryText":"#6B6B70","accent":"#5B5BF6","onAccent":"#FFFFFF","surface":"#F2F2F7","border":"#E2E2E8","selected":"accent","badge":"accent","onBadge":"#FFFFFF","tint":"#ECEBFE"},"font":{"design":"default"},"cornerRadius":16},"background":{"type":"color","color":"background"},"layout":{"spacing":16,"padding":20,"maxWidth":560,"footerDivider":false},"content":[{"id":"welcome","showIf":"winBack","type":"text","text":"welcome","style":"title","align":"center"},{"id":"title","showIf":"always","type":"text","text":"title","style":"largeTitle","weight":"bold","align":"center"},{"id":"subtitle","showIf":"always","type":"text","text":"subtitle","style":"body","align":"center","color":"secondaryText"},{"id":"features","showIf":"always","type":"features","items":[{"icon":"checkmark.circle.fill","title":"feature1"},{"icon":"checkmark.circle.fill","title":"feature2"},{"icon":"checkmark.circle.fill","title":"feature3"}],"style":"checklist","align":"leading"},{"id":"space","showIf":"always","type":"spacer","height":16,"flexible":true}],"footer":[{"id":"plans","showIf":"always","type":"plans","style":"list","packages":["$rc_weekly","$rc_annual"],"priceMode":"total","layout":"split","labels":{"title":"plan.title","price":"plan.price","priceCaption":"plan.caption","winBack":{"price":"plan.back.price","priceCaption":"plan.back.caption","badge":"plan.back.badge"}},"overrides":{"$rc_weekly":{"winBack":{"subtitle":"weekly.back.sub"}}},"showRadio":true},{"id":"cta","showIf":"always","type":"cta","text":{"default":"cta","trial":"cta.trial","winBack":"cta.back"},"subtitle":{"default":"cta.sub","trial":"cta.sub.trial","winBack":"cta.sub.back"},"height":56,"animation":"none"},{"id":"legal","showIf":"always","type":"legal","links":["restore","terms","privacy"],"labels":{"restore":"legal.restore","terms":"legal.terms","privacy":"legal.privacy"},"termsUrl":"https://x.app/terms","privacyUrl":"https://x.app/privacy"}],"close":{"show":true,"position":"trailing","delaySeconds":0,"style":"icon","opacity":0.6},"behavior":{"dismissOnPurchase":true,"haptics":true,"successAnimation":"none","parentalGate":false,"winBackOffers":true},"strings":{"welcome":"Welcome back","title":"Unlock Pro","subtitle":"Everything, without limits.","feature1":"Unlimited use","feature2":"Every feature unlocked","feature3":"No ads","plan.title":"{{product_name}}","plan.price":"{{price}}","plan.caption":"per {{period}}","plan.back.price":"{{winback_price}}","plan.back.caption":"for {{winback_length}}","plan.back.badge":"WELCOME BACK","weekly.back.sub":"just {{winback_price_per_week}} a week","cta":"Continue","cta.trial":"Start free trial","cta.back":"Come back for {{winback_price}}","cta.sub":"Cancel anytime.","cta.sub.trial":"{{trial_length}} free, then {{price}} per {{period}}.","cta.sub.back":"{{winback_price}} for {{winback_length}}, then {{price}} per {{period}}.","legal.restore":"Restore","legal.terms":"Terms","legal.privacy":"Privacy"}}}
"""#

    func testTheServersWinBackDesignDrawsForBothKindsOfCustomer() throws {
        let paywall = try PaywallCache.decode(Data(Self.serversWinBack.utf8))
        XCTAssertTrue(paywall.design.behavior.winBackOffers)
        let yearly = PaywallProductInfo(id: "pro.year", price: Decimal(string: "49.99")!, period: .init(.year), displayName: "Yearly")
        func model(eligible: Bool) -> PaywallModel {
            PaywallModel(paywall: paywall, packages: [PaywallPackage(id: "$rc_weekly", product: weekly(winBack: comeBack, eligible: eligible)), PaywallPackage(id: "$rc_annual", product: yearly)], placement: nil, live: false)
        }
        guard case .plans(let plans) = paywall.design.footer[0].kind, case .cta(let cta) = paywall.design.footer[1].kind else { return XCTFail("plans, cta") }
        let back = model(eligible: true)
        XCTAssertTrue(back.shows(paywall.design.content[0]))
        XCTAssertEqual(back.text(cta.text), "Come back for $19.99")
        XCTAssertEqual(back.text(cta.subtitle), "$19.99 for 1 year, then $9.99 per week.")
        let weeklyLabels = plans.labels(for: "$rc_weekly", offer: back.package("$rc_weekly")!.product.offer)
        XCTAssertEqual(back.text(weeklyLabels.price, about: "$rc_weekly"), "$19.99")
        XCTAssertEqual(back.text(weeklyLabels.priceCaption, about: "$rc_weekly"), "for 1 year")
        XCTAssertEqual(back.text(weeklyLabels.subtitle, about: "$rc_weekly"), "just $0.38 a week")
        XCTAssertEqual(back.text(weeklyLabels.badge, about: "$rc_weekly"), "WELCOME BACK")
        let yearlyLabels = plans.labels(for: "$rc_annual", offer: back.package("$rc_annual")!.product.offer)
        XCTAssertEqual(back.text(yearlyLabels.price, about: "$rc_annual"), "$49.99", "a plan without a win-back stays plain")

        let plain = model(eligible: false)
        XCTAssertFalse(plain.shows(paywall.design.content[0]))
        XCTAssertEqual(plain.text(cta.text), "Continue")
        let plainWeekly = plans.labels(for: "$rc_weekly", offer: plain.package("$rc_weekly")!.product.offer)
        XCTAssertEqual(plain.text(plainWeekly.price, about: "$rc_weekly"), "$9.99")
        XCTAssertNil(plainWeekly.badge)
    }

    func testTheDesignDecodesItsWinBackParts() throws {
        let d = try JSONDecoder().decode(PaywallDesign.self, from: Data(Self.design.utf8))
        XCTAssertTrue(d.behavior.winBackOffers)
        XCTAssertEqual(d.content[0].showIf, .winBack)
        guard case .plans(let plans) = d.footer[0].kind, case .cta(let cta) = d.footer[1].kind else { return XCTFail("plans and cta") }
        XCTAssertEqual(cta.text.winBack, "cta.back")
        XCTAssertEqual(cta.subtitle?.winBack, "cta.sub.back")
        let weekly = plans.labels(for: "$rc_weekly", offer: .winBack)
        XCTAssertEqual(weekly.price, "plan.back.price", "the block's win-back text")
        XCTAssertEqual(weekly.priceCaption, "weekly.back.caption", "the package's own win-back text over the block's plain one")
        XCTAssertEqual(weekly.badge, "plan.back.badge")
        XCTAssertEqual(weekly.title, "plan.title", "a field the win-back texts leave out stays plain")
        XCTAssertEqual(plans.labels(for: "$rc_weekly", offer: .none).price, "plan.price")
        XCTAssertEqual(plans.labels(for: "$rc_annual", offer: .winBack).priceCaption, "plan.caption", "another package: the block's texts only")
    }

    func testADesignWithoutTheSwitchSellsNoWinBacks() throws {
        let d = try JSONDecoder().decode(PaywallDesign.self, from: Data(#"{"behavior":{"haptics":false}}"#.utf8))
        XCTAssertFalse(d.behavior.winBackOffers, "off unless the design says so")
        let unknownCondition = try JSONDecoder().decode(PaywallDesign.self, from: Data(#"{"content":[{"id":"a","type":"text","text":"t","showIf":"winBack"}]}"#.utf8))
        XCTAssertEqual(unknownCondition.content[0].showIf, .winBack)
    }

    /// The opt-in: the same eligible customer, with the design's switch on and off.
    func testTheDesignsSwitchDecidesWhetherAPaywallWordsAndSellsTheOffer() throws {
        var d = try JSONDecoder().decode(PaywallDesign.self, from: Data(Self.design.utf8))
        let packages = [PaywallPackage(id: "$rc_weekly", product: weekly(winBack: comeBack, eligible: true))]

        let on = PaywallModel(paywall: Paywall(offeringId: "default", design: d), packages: packages, placement: nil, live: false)
        guard case .cta(let cta) = d.footer[1].kind else { return XCTFail("cta") }
        XCTAssertEqual(on.selected?.product.offer, .winBack)
        XCTAssertEqual(on.selected?.product.redeemableWinBack, comeBack, "what the purchase is made with")
        XCTAssertEqual(on.text(cta.text), "Come back for $19.99")
        XCTAssertEqual(on.text(cta.subtitle), "1 year for $19.99")
        XCTAssertTrue(on.shows(d.content[0]))
        XCTAssertEqual(on.text("weekly.back.caption", about: "$rc_weekly"), "for 1 year, then $9.99 per week")

        d.behavior.winBackOffers = false
        let off = PaywallModel(paywall: Paywall(offeringId: "default", design: d), packages: packages, placement: nil, live: false)
        XCTAssertEqual(off.selected?.product.offer, PaywallOfferState.none)
        XCTAssertNil(off.selected?.product.redeemableWinBack, "bought at the plain price")
        XCTAssertEqual(off.text(cta.text), "Continue")
        XCTAssertFalse(off.shows(d.content[0]))
        XCTAssertEqual(off.text("cta.sub.back"), " for ", "its words are empty for someone who isn't offered it")
    }

    func testThePurchaseReportSaysAWinBackStarted() {
        let info = CustomerInfo(originalAppUserId: "u", requestDate: Date(), firstSeen: Date(), entitlements: EntitlementInfos(all: [:], active: [:]), activeSubscriptions: [], allPurchasedProductIdentifiers: [], latestExpirationDate: nil, subscriptions: [:], nonSubscriptions: [], managementURL: nil, appAccountToken: "", isFromServer: true)
        let back = PaywallPurchase(customerInfo: info, packageId: "$rc_weekly", product: weekly(winBack: comeBack, eligible: true), placement: nil)
        XCTAssertTrue(back.startedWinBackOffer)
        XCTAssertFalse(back.startedFreeTrial || back.startedIntroOffer)
        XCTAssertFalse(PaywallPurchase(customerInfo: info, packageId: "$rc_weekly", product: weekly(winBack: comeBack, eligible: false), placement: nil).startedWinBackOffer)
    }

    // MARK: StoreKit's answer and the purchase

    func testTheBestEligibleOfferIsApplesFirstThatTheProductHas() {
        let offers = ["a", "b", "c"]
        XCTAssertEqual(WinBackEligibility.best(offers, id: { $0 }, eligible: ["x", "c", "b"]), "c", "Apple's order, not the product's")
        XCTAssertNil(WinBackEligibility.best(offers, id: { $0 }, eligible: ["x"]), "eligible for another product's offer only")
        XCTAssertNil(WinBackEligibility.best(offers, id: { $0 }, eligible: []), "not eligible (still subscribed, never paid long enough)")
        let unnamed: String?? = WinBackEligibility.best([String?.none], id: { $0 }, eligible: ["a"])
        XCTAssertTrue(unnamed == nil, "an offer without an id is never matched")
        XCTAssertEqual(WinBackEligibility.merged([["b", "a"], ["a", "c"], []]), ["b", "a", "c"], "Family Sharing: every status, each id once, first place kept")
    }

    func testAPurchaseKeepsItsOfferAndGetsTheCustomersToken() throws {
        let token = UUID()
        // A win-back option needs a real StoreKit offer; any other option shows the same thing:
        // the app's options stay, and the token is added beside them.
        let opts = Horse.withAppAccountToken(token, [.quantity(1)])
        XCTAssertEqual(opts.count, 2)
        XCTAssertTrue(opts.contains(.appAccountToken(token)))
        XCTAssertTrue(opts.contains(.quantity(1)))
        let own = UUID()
        XCTAssertEqual(Horse.withAppAccountToken(token, [.appAccountToken(own)]), [.appAccountToken(own)], "the app's own token is left alone")
        XCTAssertEqual(Horse.withAppAccountToken(nil, [.quantity(1)]), [.quantity(1)], "no customer yet: nothing to add")
    }

    func testAWinBackPurchaseIsNamedInTheFunnel() {
        let plain = WinBackEligibility.purchaseProps(productID: "pro.week", winBackOfferID: nil)
        XCTAssertEqual(plain.count, 1)
        XCTAssertEqual(plain["product_id"] as? String, "pro.week")
        let back = WinBackEligibility.purchaseProps(productID: "pro.week", winBackOfferID: "pro.comeback.week")
        XCTAssertEqual(back["offer_type"] as? String, "win_back")
        XCTAssertEqual(back["offer_id"] as? String, "pro.comeback.week")
    }
}
