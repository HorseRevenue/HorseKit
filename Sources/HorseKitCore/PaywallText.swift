import Foundation
import StoreKit

// MARK: - What a paywall says about a product
//
// A design writes "{{price_per_week}} per {{period}}" once; the device fills it in for each plan in
// the user's currency and the design's language. Everything here is pure over `PaywallProductInfo`,
// a plain value built from a StoreKit `Product`, so the arithmetic and the wording are tested
// without StoreKit.

public struct PaywallPeriod: Sendable, Equatable {
    public enum Unit: String, Sendable { case day, week, month, year }
    public var unit: Unit
    public var value: Int
    public init(_ unit: Unit, _ value: Int = 1) { self.unit = unit; self.value = max(1, value) }

    /// In weeks, the unit every "per" price goes through: a year is 52 of them (weekly-from-yearly
    /// is ÷52 on every paywall we ship), a month 52/12, a day 1/7.
    public var weeks: Decimal {
        let v = Decimal(value)
        switch unit {
        case .day: return v / 7
        case .week: return v
        case .month: return v * 52 / 12
        case .year: return v * 52
        }
    }

    public init?(_ p: Product.SubscriptionPeriod) {
        switch p.unit {
        case .day: self.init(storeKit: .day, p.value)
        case .week: self.init(storeKit: .week, p.value)
        case .month: self.init(storeKit: .month, p.value)
        case .year: self.init(storeKit: .year, p.value)
        @unknown default: return nil
        }
    }

    /// A period as StoreKit reports it. StoreKit reports some weekly plans as 7 days (an App
    /// Store Connect "1 Week" subscription on a real device or in Sandbox), so a whole number of
    /// weeks in days is read as weeks: "$4.99 per week", never "per 7 days". 3 days stays days.
    public init(storeKit unit: Unit, _ value: Int) {
        if unit == .day, value >= 7, value % 7 == 0 { self.init(.week, value / 7) } else { self.init(unit, value) }
    }
}

/// An introductory offer as a paywall describes it. The three kinds are three different promises.
public struct PaywallIntroOffer: Sendable, Equatable {
    public enum Kind: Sendable { case freeTrial, payUpFront, payAsYouGo }
    public var kind: Kind
    public var period: PaywallPeriod
    /// Pay as you go: how many periods at the intro price. 1 otherwise.
    public var periodCount: Int
    public var price: Decimal
    /// StoreKit's own string for `price`, when there is one.
    public var displayPrice: String?
    public init(kind: Kind, period: PaywallPeriod, periodCount: Int = 1, price: Decimal = 0, displayPrice: String? = nil) {
        self.kind = kind; self.period = period; self.periodCount = max(1, periodCount); self.price = price; self.displayPrice = displayPrice
    }
}

/// A win-back offer as a paywall describes it: what a subscriber who left pays to come back
/// (iOS 18). App Store Connect decides who may take one; StoreKit says who can right now
/// (`Horse.eligibleWinBackOffers(for:)`).
public struct PaywallWinBackOffer: Sendable, Equatable {
    public typealias Kind = PaywallIntroOffer.Kind
    /// The offer's identifier in App Store Connect ("pro.comeback.week").
    public var id: String
    public var kind: Kind
    /// One period of the offer. Pay as you go charges `price` every period, `periodCount` times;
    /// pay up front charges `price` once for all of them; a free one charges nothing.
    public var period: PaywallPeriod
    public var periodCount: Int
    public var price: Decimal
    /// StoreKit's own string for `price`, when there is one.
    public var displayPrice: String?
    public init(id: String, kind: Kind, period: PaywallPeriod, periodCount: Int = 1, price: Decimal = 0, displayPrice: String? = nil) {
        self.id = id; self.kind = kind; self.period = period; self.periodCount = max(1, periodCount); self.price = price; self.displayPrice = displayPrice
    }

    /// From StoreKit: nil for an offer without an id, or one in a mode or unit this SDK doesn't know.
    public init?(_ offer: Product.SubscriptionOffer) {
        guard let id = offer.id, let period = PaywallPeriod(offer.period) else { return nil }
        let kind: Kind
        switch offer.paymentMode {
        case .freeTrial: kind = .freeTrial
        case .payUpFront: kind = .payUpFront
        case .payAsYouGo: kind = .payAsYouGo
        default: return nil
        }
        self.init(id: id, kind: kind, period: period, periodCount: offer.periodCount, price: offer.price, displayPrice: offer.displayPrice)
    }

    /// What the whole offer costs: every period of a pay-as-you-go one, the one payment otherwise.
    public var totalPrice: Decimal {
        switch kind {
        case .freeTrial: return 0
        case .payUpFront: return price
        case .payAsYouGo: return price * Decimal(periodCount)
        }
    }

    /// How long the offer lasts, in weeks (a year is 52, as every "per" price counts it).
    public var weeks: Decimal { period.weeks * Decimal(periodCount) }
}

/// Everything a paywall's words need about one product.
public struct PaywallProductInfo: Sendable {
    public enum Kind: Sendable { case subscription, nonConsumable, consumable, nonRenewing }
    public var id: String
    public var kind: Kind
    public var price: Decimal
    /// The App Store's own string for `price` ("$39.99", "39,99 €").
    public var displayPrice: String
    public var currencyCode: String
    /// The storefront's number format for money.
    public var priceLocale: Locale
    public var period: PaywallPeriod?
    public var intro: PaywallIntroOffer?
    /// Whether this Apple ID can still take the intro offer. Until StoreKit says so, assume not:
    /// promising a trial to someone who already had one is the worse mistake.
    public var isEligibleForIntro: Bool
    public var displayName: String
    public var description: String
    /// The billing period's unit in the paywall's language, from StoreKit where it has one.
    public var periodUnitName: String?
    /// A win-back offer on this product (iOS 18), and whether this Apple ID can redeem it now.
    /// Only then does the paywall word it and buy with it: everyone else sees the plain price.
    public var winBack: PaywallWinBackOffer?
    public var isEligibleForWinBack: Bool

    public init(id: String, kind: Kind = .subscription, price: Decimal, displayPrice: String? = nil, currencyCode: String = "USD", priceLocale: Locale = Locale(identifier: "en_US"), period: PaywallPeriod? = nil, intro: PaywallIntroOffer? = nil, isEligibleForIntro: Bool = true, displayName: String = "", description: String = "", periodUnitName: String? = nil, winBack: PaywallWinBackOffer? = nil, isEligibleForWinBack: Bool = true) {
        self.id = id; self.kind = kind; self.price = price; self.currencyCode = currencyCode; self.priceLocale = priceLocale
        self.displayPrice = displayPrice ?? PaywallPricing.format(price, currencyCode: currencyCode, locale: priceLocale)
        self.period = period; self.intro = intro; self.isEligibleForIntro = isEligibleForIntro
        self.displayName = displayName; self.description = description; self.periodUnitName = periodUnitName
        self.winBack = winBack; self.isEligibleForWinBack = isEligibleForWinBack
    }

    /// From StoreKit, with words in `textLocale` (the paywall's language). Eligibility is asked
    /// separately since it is async: `Product.SubscriptionInfo.isEligibleForIntroOffer` for the
    /// intro offer, and `winBack` is the win-back offer `Horse.eligibleWinBackOffers(for:)` found
    /// this Apple ID can redeem (nil: none, or below iOS 18).
    public init(product: Product, textLocale: Locale, isEligibleForIntro: Bool = false, winBack: PaywallWinBackOffer? = nil) {
        let kind: Kind
        switch product.type {
        case .autoRenewable: kind = .subscription
        case .nonConsumable: kind = .nonConsumable
        case .consumable: kind = .consumable
        default: kind = .nonRenewing
        }
        let style = product.priceFormatStyle
        var intro: PaywallIntroOffer?
        if let offer = product.subscription?.introductoryOffer, let period = PaywallPeriod(offer.period) {
            let mode: PaywallIntroOffer.Kind?
            switch offer.paymentMode {
            case .freeTrial: mode = .freeTrial
            case .payUpFront: mode = .payUpFront
            case .payAsYouGo: mode = .payAsYouGo
            default: mode = nil
            }
            if let mode { intro = PaywallIntroOffer(kind: mode, period: period, periodCount: offer.periodCount, price: offer.price, displayPrice: offer.displayPrice) }
        }
        let period = product.subscription.flatMap { PaywallPeriod($0.subscriptionPeriod) }
        var unitName: String?
        // StoreKit's word for its own unit, unless 7 days were read as a week: then "day" is wrong.
        if #available(iOS 16.0, macOS 13.0, tvOS 16.0, watchOS 9.0, *), let unit = product.subscription?.subscriptionPeriod.unit, unit != .day || period?.unit == .day {
            unitName = unit.formatted(product.subscriptionPeriodUnitFormatStyle.locale(textLocale))
        }
        self.init(id: product.id, kind: kind, price: product.price, displayPrice: product.displayPrice, currencyCode: style.currencyCode, priceLocale: style.locale, period: period, intro: intro, isEligibleForIntro: isEligibleForIntro, displayName: product.displayName, description: product.description, periodUnitName: unitName, winBack: winBack, isEligibleForWinBack: winBack != nil)
    }

    public var isSubscription: Bool { kind == .subscription }

    /// What the selected package promises right now: a win-back offer, a trial, a paid intro, or
    /// none. A win-back this person can redeem comes first — it is what the purchase will use.
    public var offer: PaywallOfferState {
        guard isSubscription else { return .none }
        if isEligibleForWinBack, winBack != nil { return .winBack }
        guard isEligibleForIntro, let intro else { return .none }
        return intro.kind == .freeTrial ? .trial : .intro
    }

    /// The win-back offer the purchase will use: one this person can redeem, on a subscription.
    public var redeemableWinBack: PaywallWinBackOffer? { offer == .winBack ? winBack : nil }
}

/// `winBack`: a win-back offer this person can redeem (iOS 18) — what someone who left is offered
/// to come back.
public enum PaywallOfferState: Sendable, Equatable { case trial, intro, winBack, none }

// MARK: - Arithmetic

public enum PaywallPricing {
    /// The price spread over `unit` (a yearly plan per week = price ÷ 52). Non-subscriptions have no
    /// period, so their "per" price is the price itself.
    public static func price(_ p: PaywallProductInfo, per unit: PaywallPeriod.Unit) -> Decimal {
        guard let period = p.period else { return p.price }
        return p.price * PaywallPeriod(unit).weeks / period.weeks
    }

    /// The struck-through "was" price: × `multiplier`, or what `other` costs over `p`'s period (a
    /// year of it when `p` is a lifetime purchase).
    ///
    /// When `other` has no period it is a one-off, and there is nothing to spread: its price *is*
    /// the "was" price. That is the discounted-lifetime case — a sale product shown beside the
    /// full-price one — where the alternative is a multiplier, which invents a price nobody was
    /// ever charged and is wrong in every storefront whose equalized prices aren't an exact
    /// multiple.
    public static func originalPrice(_ p: PaywallProductInfo, compareAt: PaywallBlock.PlanLabels.CompareAt?, other: PaywallProductInfo?) -> Decimal? {
        if let m = compareAt?.multiplier { return p.price * Decimal(m) }
        if compareAt?.packageId != nil, let other {
            guard let otherPeriod = other.period else { return other.price }
            return other.price * (p.period?.weeks ?? 52) / otherPeriod.weeks
        }
        return nil
    }

    /// The "was" price spread over `unit` the way `price(_:per:)` spreads the price: `original` is
    /// over `p`'s period (`originalPrice` puts it there), so a yearly plan's is ÷52 per week. A
    /// one-off has no period, so its "per" figure is the "was" price itself — as its price per week
    /// is its price, and the struck figure stays beside the one it was cut to.
    public static func originalPrice(_ original: Decimal, of p: PaywallProductInfo, per unit: PaywallPeriod.Unit) -> Decimal {
        guard let period = p.period else { return original }
        return original * PaywallPeriod(unit).weeks / period.weeks
    }

    /// Whole percent saved, rounded down: against the "was" price when there is one, otherwise
    /// against the dearest plan per week among those shown.
    public static func savingsPercent(_ p: PaywallProductInfo, original: Decimal?, dearestPerWeek: Decimal?) -> Int? {
        let ratio: Decimal
        if let original, original > 0 {
            ratio = p.price / original
        } else if let dearestPerWeek, dearestPerWeek > 0, p.isSubscription {
            ratio = price(p, per: .week) / dearestPerWeek
        } else {
            return nil
        }
        var saved = (1 - ratio) * 100
        guard saved > 0 else { return 0 }
        // Rounded down in decimal (39.9 → 39, exactly 50 stays 50); `intValue` straight off a
        // 38-digit quotient overflows to nonsense.
        var whole = Decimal()
        NSDecimalRound(&whole, &saved, 0, .down)
        return NSDecimalNumber(decimal: whole).intValue
    }

    /// The dearest per-week price of the subscriptions shown, what `{{savings}}` compares with.
    public static func dearestPerWeek(_ plans: [PaywallProductInfo]) -> Decimal? {
        plans.filter(\.isSubscription).map { price($0, per: .week) }.max()
    }

    /// Money in the storefront's currency, with the currency's own decimals (none for yen).
    public static func format(_ amount: Decimal, currencyCode: String, locale: Locale) -> String {
        amount.formatted(Decimal.FormatStyle.Currency(code: currencyCode, locale: locale).rounded(rule: .toNearestOrAwayFromZero))
    }

    /// `amount` in `product`'s currency, with the currency written the way the App Store writes
    /// it in `product.displayPrice`. What every computed price on a paywall goes through, so a
    /// price per week stands beside the real price in the same currency.
    ///
    /// Foundation spells some currencies differently from the store: Romania's App Store writes
    /// "99,99 lei" and Foundation "99,99 RON" in every locale, so "~~399,99 RON~~ 99,99 lei" read
    /// like two currencies (2026-11-05).
    public static func format(_ amount: Decimal, like product: PaywallProductInfo) -> String {
        let formatted = format(amount, currencyCode: product.currencyCode, locale: product.priceLocale)
        let foundation = format(product.price, currencyCode: product.currencyCode, locale: product.priceLocale)
        return relabel(formatted, foundation: foundation, store: product.displayPrice)
    }

    /// `formatted` with the currency written the store's way.
    ///
    /// `foundation` and `store` are one real price written both ways: by Foundation in the same
    /// format as `formatted`, and by the App Store (`Product.displayPrice`). The part where they
    /// differ is found by their common start and end. Where it is the currency alone, with no
    /// digit on either side ("RON" and "lei", "US$" and "$"), and Foundation's spelling appears
    /// exactly once in `formatted`, `formatted` takes the store's spelling. Otherwise it is
    /// returned as it is: when the number itself differs ("€19.99" and "19,99 €") a guess could
    /// garble it, and the old spelling is merely inconsistent.
    public static func relabel(_ formatted: String, foundation: String, store: String) -> String {
        guard foundation != store else { return formatted }
        let f = Array(foundation), s = Array(store)
        var prefix = 0
        while prefix < min(f.count, s.count), f[prefix] == s[prefix] { prefix += 1 }
        var suffix = 0
        while suffix < min(f.count, s.count) - prefix, f[f.count - 1 - suffix] == s[s.count - 1 - suffix] { suffix += 1 }
        let foundationPart = String(f[prefix..<(f.count - suffix)])
        let storePart = String(s[prefix..<(s.count - suffix)])
        guard !foundationPart.isEmpty,
              !foundationPart.contains(where: \.isNumber),
              !storePart.contains(where: \.isNumber),
              formatted.components(separatedBy: foundationPart).count == 2
        else { return formatted }
        return formatted.replacingOccurrences(of: foundationPart, with: storePart)
    }
}

// MARK: - Words

public enum PaywallWords {
    /// "3 days", "1 week", "6 months", in `locale`.
    public static func length(_ value: Int, _ unit: PaywallPeriod.Unit, locale: Locale) -> String {
        let f = DateComponentsFormatter()
        f.unitsStyle = .full
        f.maximumUnitCount = 1
        var cal = Calendar(identifier: .gregorian)
        cal.locale = locale
        f.calendar = cal
        var c = DateComponents()
        switch unit {
        case .day: f.allowedUnits = [.day]; c.day = value
        case .week: f.allowedUnits = [.weekOfMonth]; c.weekOfMonth = value
        case .month: f.allowedUnits = [.month]; c.month = value
        case .year: f.allowedUnits = [.year]; c.year = value
        }
        return f.string(from: c) ?? "\(value) \(unit.rawValue)"
    }

    /// The bare unit — "week" — for "per {{period}}". StoreKit's word when the product brought one;
    /// otherwise "1 week" in that language with the number taken out.
    public static func unit(_ unit: PaywallPeriod.Unit, locale: Locale, storeKitName: String? = nil) -> String {
        if let storeKitName, !storeKitName.isEmpty { return storeKitName }
        if locale.identifier.hasPrefix("en") { return unit.rawValue }
        let one = length(1, unit, locale: locale)
        let digits = CharacterSet.decimalDigits
        let word = String(String.UnicodeScalarView(one.unicodeScalars.filter { !digits.contains($0) })).trimmingCharacters(in: .whitespacesAndNewlines)
        return word.isEmpty ? one : word
    }

    /// `{{period}}`: the unit for a single period ("week"), the length for more ("3 months").
    public static func period(_ p: PaywallPeriod, locale: Locale, storeKitName: String? = nil) -> String {
        p.value == 1 ? unit(p.unit, locale: locale, storeKitName: storeKitName) : length(p.value, p.unit, locale: locale)
    }

    /// A trial's length in the unit App Store Connect has it in ("3 days", "1 week"), as the
    /// dashboard's preview says it — a design that wants "7 days" words it in its own text.
    public static func trialLength(_ intro: PaywallIntroOffer, locale: Locale) -> String {
        length(intro.period.value * intro.periodCount, intro.period.unit, locale: locale)
    }

    /// "11:59:43", or "2d 03:59:43" past a day — what the dashboard's preview shows.
    public static func countdown(_ seconds: TimeInterval) -> String {
        let s = max(0, Int(seconds.rounded(.down)))
        let h = s / 3600, rest = String(format: "%02d:%02d", (s % 3600) / 60, s % 60)
        return h >= 24 ? String(format: "%dd %02d:", h / 24, h % 24) + rest : String(format: "%02d:", h) + rest
    }
}

// MARK: - Templates

/// What `{{variables}}` in one text describe.
public struct PaywallTextContext: Sendable {
    /// The plan the text is about: its own in a plan's labels, the selected one anywhere else.
    public var product: PaywallProductInfo?
    public var originalPrice: Decimal?
    public var dearestPerWeek: Decimal?
    /// The paywall's language.
    public var locale: Locale
    public var appName: String
    public var countdown: String?
    public init(product: PaywallProductInfo?, originalPrice: Decimal? = nil, dearestPerWeek: Decimal? = nil, locale: Locale, appName: String = PaywallTemplate.appName, countdown: String? = nil) {
        self.product = product; self.originalPrice = originalPrice; self.dearestPerWeek = dearestPerWeek; self.locale = locale; self.appName = appName; self.countdown = countdown
    }
}

public enum PaywallTemplate {
    private static let pattern = try! NSRegularExpression(pattern: #"\{\{\s*([a-z_]+)\s*\}\}"#)

    /// The template with every variable this SDK knows filled in. One it doesn't know stays as it
    /// was typed, so a typo shows on the preview instead of vanishing.
    public static func render(_ template: String, _ ctx: PaywallTextContext) -> String {
        guard template.contains("{{") else { return template }
        let ns = template as NSString
        var out = ""
        var last = 0
        for m in pattern.matches(in: template, range: NSRange(location: 0, length: ns.length)) {
            out += ns.substring(with: NSRange(location: last, length: m.range.location - last))
            let name = ns.substring(with: m.range(at: 1))
            out += value(name, ctx) ?? ns.substring(with: m.range)
            last = m.range.location + m.range.length
        }
        out += ns.substring(from: last)
        return out
    }

    /// One variable's value; nil = unknown name. A known one with nothing to say (a trial's length
    /// for a plan without a trial) is empty.
    public static func value(_ name: String, _ ctx: PaywallTextContext) -> String? {
        let p = ctx.product
        let money = { (amount: Decimal) -> String in
            guard let p else { return "" }
            return PaywallPricing.format(amount, like: p)
        }
        // The compare-at price per unit, beside `price_per_…`: "~~$1.92~~ $0.96 per week".
        let originalPer = { (unit: PaywallPeriod.Unit) -> String in
            guard let p, let original = ctx.originalPrice else { return "" }
            return money(PaywallPricing.originalPrice(original, of: p, per: unit))
        }
        switch name {
        case "price": return p?.displayPrice ?? ""
        case "price_per_day": return p.map { money(PaywallPricing.price($0, per: .day)) } ?? ""
        case "price_per_week": return p.map { money(PaywallPricing.price($0, per: .week)) } ?? ""
        case "price_per_month": return p.map { money(PaywallPricing.price($0, per: .month)) } ?? ""
        case "price_per_year": return p.map { money(PaywallPricing.price($0, per: .year)) } ?? ""
        case "period": return p?.period.map { PaywallWords.period($0, locale: ctx.locale, storeKitName: p?.periodUnitName) } ?? ""
        case "period_length": return p?.period.map { PaywallWords.length($0.value, $0.unit, locale: ctx.locale) } ?? ""
        case "trial_length":
            guard let intro = p?.intro, intro.kind == .freeTrial else { return "" }
            return PaywallWords.trialLength(intro, locale: ctx.locale)
        case "trial_days":
            // "7 days" for a one-week trial, as many of our paywalls say it. Months and years
            // aren't a fixed number of days, so they read as `trial_length` does.
            guard let intro = p?.intro, intro.kind == .freeTrial else { return "" }
            let n = intro.period.value * intro.periodCount
            switch intro.period.unit {
            case .day: return PaywallWords.length(n, .day, locale: ctx.locale)
            case .week: return PaywallWords.length(n * 7, .day, locale: ctx.locale)
            default: return PaywallWords.trialLength(intro, locale: ctx.locale)
            }
        case "intro_price":
            guard let intro = p?.intro, intro.kind != .freeTrial else { return "" }
            return intro.displayPrice ?? money(intro.price)
        case "intro_length":
            guard let intro = p?.intro else { return "" }
            return PaywallWords.length(intro.period.value * intro.periodCount, intro.period.unit, locale: ctx.locale)
        // Win-back words exist only for someone who can redeem the offer, so no one is shown a
        // price they won't be charged — unlike the intro's, which the variants alone keep apart.
        case "winback_price":
            guard let w = p?.redeemableWinBack, w.kind != .freeTrial else { return "" }
            return w.displayPrice ?? money(w.price)
        case "winback_length":
            guard let w = p?.redeemableWinBack else { return "" }
            return PaywallWords.length(w.period.value * w.periodCount, w.period.unit, locale: ctx.locale)
        case "winback_period":
            guard let w = p?.redeemableWinBack else { return "" }
            return PaywallWords.period(w.period, locale: ctx.locale)
        case "winback_price_per_week":
            guard let w = p?.redeemableWinBack, w.weeks > 0 else { return "" }
            return money(w.totalPrice / w.weeks)
        case "original_price": return ctx.originalPrice.map(money) ?? ""
        case "original_price_per_week": return originalPer(.week)
        case "original_price_per_month": return originalPer(.month)
        case "original_price_per_year": return originalPer(.year)
        case "savings":
            guard let p, let pct = PaywallPricing.savingsPercent(p, original: ctx.originalPrice, dearestPerWeek: ctx.dearestPerWeek) else { return "" }
            return (Double(pct) / 100).formatted(.percent.locale(ctx.locale))
        case "product_name": return p?.displayName ?? ""
        case "product_description": return p?.description ?? ""
        case "app_name": return ctx.appName
        case "countdown": return ctx.countdown ?? ""
        default: return nil
        }
    }

    /// The text of a block that changes with the selected package.
    public static func variant(_ v: PaywallBlock.Variants, for p: PaywallProductInfo?) -> String {
        guard let p else { return v.default }
        if !p.isSubscription, let l = v.lifetime { return l }
        switch p.offer {
        case .trial: return v.trial ?? v.default
        case .intro: return v.intro ?? v.default
        case .winBack: return v.winBack ?? v.default
        case .none: return v.default
        }
    }

    /// Whether a block with this condition shows while `p` is selected.
    public static func shows(_ condition: PaywallCondition, for p: PaywallProductInfo?) -> Bool {
        switch condition {
        case .always: return true
        case .trial: return p?.offer == .trial
        case .noTrial: return p?.offer != .trial
        case .intro: return p?.offer == .intro
        case .winBack: return p?.offer == .winBack
        case .subscription: return p?.isSubscription == true
        case .lifetime: return p.map { !$0.isSubscription } ?? false
        }
    }

    /// Whether a block limited to some placements shows for the placement the paywall opened from.
    public static func shows(placements: [String]?, current: String?) -> Bool {
        guard let placements else { return true }
        guard let current else { return false }
        return placements.contains(current)
    }

    public static var appName: String {
        (Bundle.main.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String) ?? (Bundle.main.object(forInfoDictionaryKey: "CFBundleName") as? String) ?? ""
    }
}
