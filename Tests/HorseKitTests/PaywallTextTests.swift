import XCTest
@testable import HorseKitCore

final class PaywallTextTests: XCTestCase {
    private let en = Locale(identifier: "en_US")
    private let de = Locale(identifier: "de_DE")

    private var yearly: PaywallProductInfo { .init(id: "app.year", price: Decimal(string: "39.99")!, period: .init(.year), intro: .init(kind: .freeTrial, period: .init(.day, 3)), displayName: "Yearly") }
    private var weekly: PaywallProductInfo { .init(id: "app.week", price: Decimal(string: "6.99")!, period: .init(.week), displayName: "Weekly") }
    private var lifetime: PaywallProductInfo { .init(id: "app.life", kind: .nonConsumable, price: Decimal(string: "59.99")!, displayName: "Lifetime") }

    private func render(_ t: String, _ p: PaywallProductInfo?, original: Decimal? = nil, dearest: Decimal? = nil, locale: Locale? = nil, countdown: String? = nil) -> String {
        PaywallTemplate.render(t, PaywallTextContext(product: p, originalPrice: original, dearestPerWeek: dearest, locale: locale ?? en, appName: "Acme", countdown: countdown))
    }

    func testPricesPerUnitGoThroughWeeks() {
        XCTAssertEqual(render("{{price}}", yearly), "$39.99")
        XCTAssertEqual(render("{{price_per_week}}", yearly), "$0.77", "39.99 ÷ 52")
        XCTAssertEqual(render("{{price_per_month}}", yearly), "$3.33", "39.99 ÷ 12")
        XCTAssertEqual(render("{{price_per_day}}", weekly), "$1.00")
        XCTAssertEqual(render("{{price_per_year}}", weekly), "$363.48", "6.99 × 52")
        let monthly = PaywallProductInfo(id: "m", price: Decimal(string: "9.99")!, period: .init(.month))
        XCTAssertEqual(render("{{price_per_week}}", monthly), "$2.31", "9.99 × 12 ÷ 52 = 2.305…, rounded half away from zero")
        XCTAssertEqual(render("{{price_per_week}}", lifetime), "$59.99", "no period: the price itself")
    }

    func testMoneyIsInTheStorefrontsCurrencyAndDecimals() {
        let euro = PaywallProductInfo(id: "e", price: Decimal(string: "39.99")!, currencyCode: "EUR", priceLocale: de, period: .init(.year))
        XCTAssertEqual(render("{{price}}", euro), "39,99\u{00A0}€")
        XCTAssertEqual(render("{{price_per_week}}", euro), "0,77\u{00A0}€")
        let yen = PaywallProductInfo(id: "y", price: 4800, currencyCode: "JPY", priceLocale: Locale(identifier: "ja_JP"), period: .init(.year))
        XCTAssertEqual(render("{{price_per_week}}", yen).filter(\.isNumber), "92", "yen has no decimals: 4800 ÷ 52 = 92.3")
        let storeKit = PaywallProductInfo(id: "s", price: Decimal(string: "4.99")!, displayPrice: "4,99 $ US", period: .init(.month))
        XCTAssertEqual(render("{{price}}", storeKit), "4,99 $ US", "StoreKit's own string wins for the price itself")
    }

    /// StoreKit reports some weekly plans as 7 days; the paywall still says "per week".
    func testSevenDaysFromStoreKitIsAWeek() {
        XCTAssertEqual(PaywallPeriod(storeKit: .day, 7), PaywallPeriod(.week))
        XCTAssertEqual(PaywallPeriod(storeKit: .day, 14), PaywallPeriod(.week, 2))
        XCTAssertEqual(PaywallPeriod(storeKit: .day, 3), PaywallPeriod(.day, 3))
        XCTAssertEqual(PaywallPeriod(storeKit: .month, 1), PaywallPeriod(.month))
        let reported = PaywallProductInfo(id: "w", price: Decimal(string: "4.99")!, period: PaywallPeriod(storeKit: .day, 7))
        XCTAssertEqual(render("{{price}} per {{period}}", reported), "$4.99 per week")
        XCTAssertEqual(render("{{price_per_week}}", reported), "$4.99")
    }

    func testPeriodsAndLengthsInTheTextsLanguage() {
        XCTAssertEqual(render("per {{period}}", weekly), "per week")
        XCTAssertEqual(render("{{period_length}}", yearly), "1 year")
        XCTAssertEqual(render("{{period}}", PaywallProductInfo(id: "q", price: 1, period: .init(.month, 3))), "3 months")
        XCTAssertEqual(render("{{period}}", weekly, locale: de), "Woche")
        XCTAssertEqual(render("{{trial_length}}", yearly), "3 days")
        XCTAssertEqual(render("{{trial_length}}", yearly, locale: de), "3 Tage")
        XCTAssertEqual(render("{{trial_length}}", weekly), "", "no trial, nothing to say")
        XCTAssertEqual(render("{{trial_days}}", yearly), "3 days")
        XCTAssertEqual(render("{{trial_days}}", weekly), "")
        let weekTrial = PaywallProductInfo(id: "app.week", price: Decimal(string: "6.99")!, period: .init(.week), intro: .init(kind: .freeTrial, period: .init(.week, 1)), displayName: "Weekly")
        XCTAssertEqual(render("{{trial_length}}", weekTrial), "1 week")
        XCTAssertEqual(render("{{trial_days}}", weekTrial), "7 days", "a week's trial in days, the way many paywalls say it")
        XCTAssertEqual(render("{{trial_days}}", weekTrial, locale: de), "7 Tage")
        var sk = weekly
        sk.periodUnitName = "semana"
        XCTAssertEqual(render("{{period}}", sk), "semana", "StoreKit's word when the product brought one")
    }

    func testIntroOffers() {
        let payAsYouGo = PaywallProductInfo(id: "p", price: Decimal(string: "9.99")!, period: .init(.month), intro: .init(kind: .payAsYouGo, period: .init(.month), periodCount: 3, price: Decimal(string: "0.99")!))
        XCTAssertEqual(render("{{intro_price}} for {{intro_length}}, then {{price}}", payAsYouGo), "$0.99 for 3 months, then $9.99")
        XCTAssertEqual(render("{{intro_price}}", yearly), "", "a free trial has no intro price")
        XCTAssertEqual(payAsYouGo.offer, .intro)
        XCTAssertEqual(yearly.offer, .trial)
        var used = yearly
        used.isEligibleForIntro = false
        XCTAssertEqual(used.offer, .none, "a trial already taken is no trial")
        XCTAssertEqual(lifetime.offer, .none)
    }

    func testOriginalPriceAndSavings() {
        let shown = [yearly, weekly]
        let dearest = PaywallPricing.dearestPerWeek(shown)
        XCTAssertEqual(dearest, Decimal(string: "6.99"))
        XCTAssertEqual(render("Save {{savings}}", yearly, dearest: dearest), "Save 88%", "1 − 0.769/6.99 = 88.99…%, rounded down")
        XCTAssertEqual(render("{{savings}}", weekly, dearest: dearest), "0%")
        let doubled = PaywallPricing.originalPrice(yearly, compareAt: .init(multiplier: 2), other: nil)
        XCTAssertEqual(render("~~{{original_price}}~~ {{price}} · {{savings}} off", yearly, original: doubled), "~~$79.98~~ $39.99 · 50% off")
        let asWeekly = PaywallPricing.originalPrice(yearly, compareAt: .init(packageId: "w"), other: weekly)
        XCTAssertEqual(render("{{original_price}}", yearly, original: asWeekly), "$363.48", "a year of the weekly plan")
        XCTAssertEqual(PaywallPricing.originalPrice(lifetime, compareAt: .init(packageId: "w"), other: weekly), Decimal(string: "363.48"), "a lifetime purchase compares with a year")
        XCTAssertNil(PaywallPricing.originalPrice(yearly, compareAt: nil, other: weekly))
        // A sale one-off beside the full-price one: there is no period to spread, so the "was"
        // price is simply what the other product costs.
        let fullPrice = PaywallProductInfo(id: "lifetime.full", kind: .nonConsumable, price: 29.99)
        let onSale = PaywallProductInfo(id: "lifetime.sale", kind: .nonConsumable, price: 14.99)
        let wasFull = PaywallPricing.originalPrice(onSale, compareAt: .init(packageId: "full"), other: fullPrice)
        XCTAssertEqual(wasFull, Decimal(string: "29.99"), "one-off against one-off is price against price")
        XCTAssertEqual(render("~~{{original_price}}~~ {{price}} · {{savings}} off", onSale, original: wasFull),
                       "~~$29.99~~ $14.99 · 50% off")
        XCTAssertEqual(render("{{savings}}", lifetime, dearest: dearest), "", "nothing to compare a lifetime purchase with")
        XCTAssertEqual(render("{{savings}}", yearly, dearest: dearest, locale: de), "88\u{00A0}%")
    }

    func testTheWasPriceSpreadsOverAUnitLikeThePrice() {
        // A yearly row: the struck weekly figure over the real one, compareAt × 2.
        let year = PaywallProductInfo(id: "pro.year", price: Decimal(string: "49.99")!, period: .init(.year))
        let doubled = PaywallPricing.originalPrice(year, compareAt: .init(multiplier: 2), other: nil)
        XCTAssertEqual(render("~~{{original_price_per_week}}~~ {{price_per_week}} per week", year, original: doubled), "~~$1.92~~ $0.96 per week", "99.98 ÷ 52 over 49.99 ÷ 52")
        XCTAssertEqual(render("{{original_price_per_month}} · {{original_price_per_year}}", year, original: doubled), "$8.33 · $99.98")
        let month = PaywallProductInfo(id: "app.month", price: Decimal(string: "9.99")!, period: .init(.month))
        let monthDoubled = PaywallPricing.originalPrice(month, compareAt: .init(multiplier: 2), other: nil)
        XCTAssertEqual(render("{{original_price_per_week}} · {{original_price_per_year}}", month, original: monthDoubled), "$4.61 · $239.76", "19.98 × 12 ÷ 52, and a year of it")
        // Against another plan: a year of the weekly plan is, per week, the weekly price.
        let asWeekly = PaywallPricing.originalPrice(yearly, compareAt: .init(packageId: "w"), other: weekly)
        XCTAssertEqual(render("{{original_price_per_week}}", yearly, original: asWeekly), "$6.99")
        // A one-off has no period: like its price per week, its "was" per week is the "was" price.
        let onSale = PaywallProductInfo(id: "lifetime.sale", kind: .nonConsumable, price: Decimal(string: "14.99")!)
        let wasFull = PaywallPricing.originalPrice(onSale, compareAt: .init(packageId: "full"), other: .init(id: "lifetime.full", kind: .nonConsumable, price: Decimal(string: "29.99")!))
        XCTAssertEqual(render("~~{{original_price_per_week}}~~ {{price_per_week}}", onSale, original: wasFull), "~~$29.99~~ $14.99")
        // No compare-at, or no plan: nothing, never the variable as typed.
        XCTAssertEqual(render("[{{original_price_per_week}}{{original_price_per_month}}{{original_price_per_year}}]", year), "[]")
        XCTAssertEqual(render("[{{original_price_per_week}}]", nil, original: 10), "[]")
        XCTAssertEqual(render("{{original_price_per_week}}", year, original: doubled, locale: de), "$1.92", "money is the storefront's, whatever the paywall's language")
    }

    func testOtherVariables() {
        XCTAssertEqual(render("{{product_name}} — {{app_name}}", yearly), "Yearly — Acme")
        XCTAssertEqual(render("Ends in {{countdown}}", nil, countdown: "11:59:43"), "Ends in 11:59:43")
        XCTAssertEqual(render("{{ price }}", yearly), "$39.99", "spaces inside the braces")
        XCTAssertEqual(render("Only {{prise}} today", yearly), "Only {{prise}} today", "an unknown variable stays as typed")
        XCTAssertEqual(render("No variables", nil), "No variables")
        XCTAssertEqual(render("{{price}}", nil), "", "no plan selected yet")
    }

    func testCountdown() {
        XCTAssertEqual(PaywallWords.countdown(43_183), "11:59:43")
        // 2 days, 3 h, 59 min, 43 s. Written out: Xcode 16 (CI's toolchain) can't type-check the sum, typed or not.
        XCTAssertEqual(PaywallWords.countdown(187_183), "2d 03:59:43")
        XCTAssertEqual(PaywallWords.countdown(-5), "00:00:00")
    }

    func testVariantsFollowTheSelectedPlan() {
        let v = PaywallBlock.Variants(default: "cta", trial: "cta.trial", intro: "cta.intro", lifetime: "cta.life")
        XCTAssertEqual(PaywallTemplate.variant(v, for: yearly), "cta.trial")
        XCTAssertEqual(PaywallTemplate.variant(v, for: weekly), "cta")
        XCTAssertEqual(PaywallTemplate.variant(v, for: lifetime), "cta.life")
        var used = yearly
        used.isEligibleForIntro = false
        XCTAssertEqual(PaywallTemplate.variant(v, for: used), "cta", "never promise a trial to someone who had one")
        let intro = PaywallProductInfo(id: "i", price: 9.99, period: .init(.month), intro: .init(kind: .payUpFront, period: .init(.month), price: 1))
        XCTAssertEqual(PaywallTemplate.variant(v, for: intro), "cta.intro")
        XCTAssertEqual(PaywallTemplate.variant(.init(default: "cta"), for: yearly), "cta", "no trial text: the default")
        XCTAssertEqual(PaywallTemplate.variant(v, for: nil), "cta")
    }

    func testConditionsAndPlacements() {
        XCTAssertTrue(PaywallTemplate.shows(.trial, for: yearly))
        XCTAssertFalse(PaywallTemplate.shows(.noTrial, for: yearly))
        XCTAssertTrue(PaywallTemplate.shows(.noTrial, for: weekly))
        XCTAssertFalse(PaywallTemplate.shows(.intro, for: yearly))
        XCTAssertTrue(PaywallTemplate.shows(.subscription, for: weekly))
        XCTAssertTrue(PaywallTemplate.shows(.lifetime, for: lifetime))
        XCTAssertFalse(PaywallTemplate.shows(.lifetime, for: weekly))
        XCTAssertTrue(PaywallTemplate.shows(.always, for: nil))
        XCTAssertTrue(PaywallTemplate.shows(placements: nil, current: nil))
        XCTAssertTrue(PaywallTemplate.shows(placements: ["onboarding"], current: "onboarding"))
        XCTAssertFalse(PaywallTemplate.shows(placements: ["onboarding"], current: "settings"))
        XCTAssertFalse(PaywallTemplate.shows(placements: ["onboarding"], current: nil), "no placement: blocks meant for one stay hidden")
    }
}
