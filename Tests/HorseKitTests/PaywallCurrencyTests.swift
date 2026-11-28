import Foundation
import Testing
@testable import HorseKitCore

/// Prices the SDK works out (per week, the "was" price, …) wear the App Store's spelling of the
/// currency, so they stand beside the real price in the same currency.
struct PaywallCurrencyTests {
    private let nbsp = "\u{00A0}"

    private func render(_ t: String, _ p: PaywallProductInfo, original: Decimal? = nil) -> String {
        PaywallTemplate.render(t, PaywallTextContext(product: p, originalPrice: original, locale: Locale(identifier: "en_US")))
    }

    private func yearly(_ price: String, _ currency: String, _ locale: String, store: String?) -> PaywallProductInfo {
        PaywallProductInfo(id: "app.year", price: Decimal(string: price)!, displayPrice: store, currencyCode: currency, priceLocale: Locale(identifier: locale), period: .init(.year))
    }

    /// A Romanian device (2026-11-05): the store writes "99,99 lei", Foundation "99,99 RON" with a
    /// non-breaking space, in every locale.
    @Test func romaniaReadsLeiLikeTheStore() {
        #expect(PaywallPricing.relabel("399,99\(nbsp)RON", foundation: "99,99\(nbsp)RON", store: "99,99 lei") == "399,99 lei")
        #expect(PaywallPricing.relabel("399,99 RON", foundation: "99,99 RON", store: "99,99 lei") == "399,99 lei")

        let ro = yearly("99.99", "RON", "ro_RO", store: "99,99 lei")
        #expect(render("{{price}}", ro) == "99,99 lei")
        #expect(render("{{price_per_week}}", ro) == "1,92 lei", "99.99 ÷ 52")
        #expect(render("{{price_per_month}}", ro) == "8,33 lei")
        #expect(render("{{original_price}}", ro, original: Decimal(string: "399.99")!) == "399,99 lei")
        #expect(render("{{original_price_per_week}}", ro, original: Decimal(string: "399.99")!) == "7,69 lei")
        #expect(PaywallPricing.format(Decimal(string: "1.92")!, like: yearly("99.99", "RON", "en_RO", store: "99,99 lei")) == "1,92 lei")
    }

    /// A currency written before the number is relabelled the same way.
    @Test func aCurrencyWrittenFirst() {
        #expect(PaywallPricing.relabel("US$79.99", foundation: "US$19.99", store: "$19.99") == "$79.99")
        #expect(PaywallPricing.relabel("RON 399.99", foundation: "RON 99.99", store: "lei 99.99") == "lei 399.99")

        let ca = yearly("19.99", "USD", "en_CA", store: "$19.99")
        #expect(render("{{price_per_week}}", ca) == "$0.38", "Foundation writes US$0.38")
    }

    @Test func identicalSpellingsAreLeftAlone() {
        #expect(PaywallPricing.relabel("$79.99", foundation: "$19.99", store: "$19.99") == "$79.99")
        #expect(PaywallPricing.relabel("79,99\(nbsp)€", foundation: "19,99\(nbsp)€", store: "19,99\(nbsp)€") == "79,99\(nbsp)€")

        let us = yearly("39.99", "USD", "en_US", store: nil)
        #expect(render("{{price_per_week}}", us) == "$0.77")
        let de = yearly("39.99", "EUR", "de_DE", store: "39,99\(nbsp)€")
        #expect(render("{{price_per_week}}", de) == "0,77\(nbsp)€")
    }

    /// When the number is written differently too, nothing is guessed at: the computed price keeps
    /// Foundation's spelling rather than risk a garbled number.
    @Test func aDifferentNumberFormatIsLeftAlone() {
        #expect(PaywallPricing.relabel("€79.99", foundation: "€19.99", store: "19,99 €") == "€79.99")
        #expect(PaywallPricing.relabel("1.399,99 RON", foundation: "1.099,99 RON", store: "1099,99 lei") == "1.399,99 RON")

        let eu = yearly("19.99", "EUR", "en_US", store: "19,99 €")
        #expect(render("{{price}}", eu) == "19,99 €", "the store's own string for the price itself")
        #expect(render("{{price_per_week}}", eu) == "€0.38")
    }

    /// The store adding words, or Foundation's spelling turning up twice, is no clean swap either.
    @Test func noCleanSwapIsLeftAlone() {
        #expect(PaywallPricing.relabel("$79.99", foundation: "$19.99", store: "$19.99 USD") == "$79.99", "nothing to replace")
        #expect(PaywallPricing.relabel("RON 79,99 RON", foundation: "99,99 RON", store: "99,99 lei") == "RON 79,99 RON", "twice: which one?")
    }
}
