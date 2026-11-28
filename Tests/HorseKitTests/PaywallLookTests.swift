import XCTest
import SwiftUI
@_spi(HorseKitUI) @testable import HorseKitCore
@testable import HorseKitUI

/// 1.6: plan texts per offer, and the look options a design can now set.
final class PaywallLookTests: XCTestCase {
    private func design(_ json: String) throws -> PaywallDesign { try JSONDecoder().decode(PaywallDesign.self, from: Data(json.utf8)) }

    private static let plansJSON = """
    {"footer":[{"id":"plans","type":"plans","layout":"stacked","titleColor":"accent",
      "labels":{"title":"t","price":"p","priceCaption":"c","badge":"b","trial":{"price":"trial.p","priceCaption":"trial.c"},"intro":{"badge":"intro.b"}},
      "overrides":{
        "$rc_weekly":{"price":"w.p","intro":{"price":"w.intro.p","priceCaption":"w.intro.c"}},
        "$rc_annual":{"badge":"y.b","trial":{"badge":"y.trial.b"}}
      }}]}
    """

    private func plans() throws -> PaywallBlock.Plans {
        guard case .plans(let p) = try design(Self.plansJSON).footer.first?.kind else { throw XCTSkip("no plans") }
        return p
    }

    func testPlainLabelsWithoutAnOffer() throws {
        let p = try plans()
        XCTAssertEqual(p.layout, .stacked)
        XCTAssertEqual(p.titleColor, "accent")
        let weekly = p.labels(for: "$rc_weekly", offer: .none)
        XCTAssertEqual(weekly.price, "w.p", "the package's own price")
        XCTAssertEqual(weekly.priceCaption, "c", "the block's where the package has none")
        XCTAssertEqual(weekly.badge, "b")
    }

    func testAnEligibleIntroTakesTheIntroTextsPackageFirst() throws {
        let weekly = try plans().labels(for: "$rc_weekly", offer: .intro)
        XCTAssertEqual(weekly.price, "w.intro.p", "the package's intro text beats everything")
        XCTAssertEqual(weekly.priceCaption, "w.intro.c")
        XCTAssertEqual(weekly.badge, "intro.b", "the block's intro text beats the plain badge")
        XCTAssertEqual(weekly.title, "t", "nothing for the title in any offer: the plain one")
    }

    func testAnEligibleTrialTakesTheTrialTexts() throws {
        let yearly = try plans().labels(for: "$rc_annual", offer: .trial)
        XCTAssertEqual(yearly.price, "trial.p", "the block's trial price")
        XCTAssertEqual(yearly.priceCaption, "trial.c")
        XCTAssertEqual(yearly.badge, "y.trial.b", "the package's trial badge over its plain one and the block's")
        // The same plan without the offer (already used): the plain words, never the trial's.
        let used = try plans().labels(for: "$rc_annual", offer: .none)
        XCTAssertEqual(used.price, "p")
        XCTAssertEqual(used.badge, "y.b")
    }

    func testOfferStateFollowsEligibility() {
        let trial = PaywallIntroOffer(kind: .freeTrial, period: .init(.day, 3))
        let intro = PaywallIntroOffer(kind: .payAsYouGo, period: .init(.week), price: Decimal(string: "0.99")!)
        XCTAssertEqual(PaywallProductInfo(id: "y", price: 40, period: .init(.year), intro: trial, isEligibleForIntro: true).offer, .trial)
        XCTAssertEqual(PaywallProductInfo(id: "y", price: 40, period: .init(.year), intro: trial, isEligibleForIntro: false).offer, .none, "a trial already used is no trial")
        XCTAssertEqual(PaywallProductInfo(id: "w", price: 7, period: .init(.week), intro: intro, isEligibleForIntro: true).offer, .intro)
        XCTAssertEqual(PaywallProductInfo(id: "l", kind: .nonConsumable, price: 80, intro: nil).offer, .none)
    }

    func testNewLookFieldsDecodeAndDefault() throws {
        let d = try design("""
        {"layout":{"footerBackground":"surface","footerDivider":true},
         "content":[{"id":"t","type":"text","text":"t","font":"serif","icon":"checkmark.shield.fill","iconColor":"#22A04B"},
                    {"id":"f","type":"features","items":[{"title":"x","icon":"car.fill"}],"iconBackground":"#FFD6E6"}],
         "footer":[{"id":"c","type":"cta","text":{"default":"c"},"icon":"arrow.right","subtitleIcon":"checkmark.shield.fill","subtitleIconColor":"#22A04B"},
                   {"id":"l","type":"legal","links":["restore"],"note":"n","noteIcon":"apple.logo"}]}
        """)
        XCTAssertEqual(d.layout.footerBackground, "surface")
        XCTAssertTrue(d.layout.footerDivider)
        guard case .text(let t) = d.content[0].kind, case .features(let f) = d.content[1].kind,
              case .cta(let c) = d.footer[0].kind, case .legal(let l) = d.footer[1].kind else { return XCTFail("kinds") }
        XCTAssertEqual(t.font, .serif)
        XCTAssertEqual(t.icon, "checkmark.shield.fill")
        XCTAssertEqual(f.iconBackground, "#FFD6E6")
        XCTAssertEqual(c.icon, "arrow.right")
        XCTAssertEqual(c.subtitleIconColor, "#22A04B")
        XCTAssertEqual(l.note, "n")
        XCTAssertEqual(l.noteIcon, "apple.logo")
        // Missing or wrong: the defaults, never a failure.
        let plain = try design(#"{"layout":{"footerDivider":"yes"},"content":[{"id":"t","type":"text","text":"t","font":"comic"}],"footer":[{"id":"p","type":"plans","layout":"diagonal"}]}"#)
        XCTAssertFalse(plain.layout.footerDivider)
        XCTAssertNil(plain.layout.footerBackground)
        guard case .text(let pt) = plain.content[0].kind, case .plans(let pp) = plain.footer[0].kind else { return XCTFail("kinds") }
        XCTAssertNil(pt.font, "an unknown font design is the theme's")
        XCTAssertEqual(pp.layout, .split)
    }

    /// 1.11: on a wide screen, the page beside the background.
    func testWideLayoutDecodesAndDefaultsToTheColumn() throws {
        XCTAssertEqual(try design(#"{"layout":{"wide":"split"}}"#).layout.wide, .split)
        XCTAssertEqual(try design(#"{"layout":{"wide":"column"}}"#).layout.wide, .column)
        XCTAssertEqual(try design(#"{"layout":{}}"#).layout.wide, .column, "no choice is the column, as before")
        XCTAssertEqual(try design(#"{"layout":{"wide":"diagonal"}}"#).layout.wide, .column, "an unknown one is the column")
    }

    /// 1.9: a badge on the name's line, and type of the design's own for the badge and the button.
    func testInlineBadgeAndTheDesignsOwnTypeDecodeAndDefault() throws {
        let d = try design("""
        {"footer":[{"id":"p","type":"plans","badgePosition":"inline","badgeFont":{"size":14,"weight":"bold"}},
                   {"id":"c","type":"cta","text":{"default":"c"},"font":{"size":18,"weight":"bold"}}]}
        """)
        guard case .plans(let plans) = d.footer[0].kind, case .cta(let cta) = d.footer[1].kind else { return XCTFail("kinds") }
        XCTAssertEqual(plans.badgePosition, .inline)
        XCTAssertEqual(plans.badgeFont, .init(size: 14, weight: .bold))
        XCTAssertEqual(cta.font, .init(size: 18, weight: .bold))
        // Missing, unknown or nonsense: the look before 1.9, never a failure.
        let plain = try design(#"{"footer":[{"id":"p","type":"plans","badgePosition":"floating","badgeFont":{"size":-3,"weight":"ultra"}},{"id":"c","type":"cta","text":{"default":"c"},"font":{"weight":"medium"}},{"id":"b","type":"cta","text":{"default":"c"},"font":"big"},{"id":"q","type":"plans"}]}"#)
        guard case .plans(let odd) = plain.footer[0].kind, case .cta(let weightOnly) = plain.footer[1].kind,
              case .cta(let bare) = plain.footer[2].kind, case .plans(let plainPlans) = plain.footer[3].kind else { return XCTFail("kinds") }
        XCTAssertEqual(odd.badgePosition, .edge, "an unknown position is the edge")
        XCTAssertEqual(odd.badgeFont, .init(), "a size below zero and an unknown weight are the badge's own")
        XCTAssertEqual(plainPlans.badgePosition, .edge)
        XCTAssertNil(plainPlans.badgeFont)
        XCTAssertEqual(weightOnly.font, .init(weight: .medium), "a weight alone keeps the headline's size")
        XCTAssertNil(bare.font)
        XCTAssertEqual(bare.height, 56)
    }

    func testTheButtonsTypeIsTheHeadlineUnlessTheDesignSetsItsOwn() {
        let system = PaywallTheme(theme: try! design("{}").theme)
        XCTAssertEqual(system.font(nil, .headline), system.font(.headline), "no font: as before")
        XCTAssertEqual(system.font(.init(weight: .bold), .headline), system.font(.headline, weight: .bold), "a weight alone: the style's size")
        XCTAssertEqual(system.font(.init(size: 18), .headline), Font.system(size: 18, weight: .semibold, design: .default), "a size alone: the headline's weight")
        XCTAssertEqual(system.font(.init(size: 18, weight: .bold), .headline, scale: 1.5), Font.system(size: 27, weight: .bold, design: .default), "the system font grows with Dynamic Type")
        let urbanist = PaywallTheme(theme: try! design(#"{"theme":{"font":{"family":"Urbanist"}}}"#).theme)
        XCTAssertEqual(urbanist.font(.init(size: 18, weight: .bold), .headline, scale: 1.5), Font.custom("Urbanist", size: 18, relativeTo: .headline).weight(.bold), "a bundled font grows on its own")
    }

    func testTheAppsColoursWinByNameAndThroughChains() throws {
        let d = try design(##"{"theme":{"colors":{"accent":"#5B5BF6","selected":"accent","badge":"selected","text":"#111111"}}}"##)
        let red = Color(paywallHex: "#FF0000")!
        let blue = Color(paywallHex: "#0000FF")!
        var theme = PaywallTheme(theme: d.theme)
        XCTAssertEqual(theme.color("selected", "text"), Color(paywallHex: "#5B5BF6"), "the design's own chain")
        theme.overrides = ["accent": red]
        XCTAssertEqual(theme.color("accent", "text"), red)
        XCTAssertEqual(theme.color("selected", "text"), red, "selected names accent, which the app replaced")
        XCTAssertEqual(theme.color("badge", "text"), red, "two steps down the chain")
        XCTAssertEqual(theme.color("text", "accent"), Color(paywallHex: "#111111"), "a name the app left alone keeps the design's colour")
        XCTAssertEqual(theme.color("#00FF00", "text"), Color(paywallHex: "#00FF00"), "a hex value is a hex value")
        theme.overrides["selected"] = blue
        XCTAssertEqual(theme.color("selected", "text"), blue, "replacing the name itself beats its chain")
        XCTAssertEqual(theme.color("badge", "text"), blue)
    }

    func testTintAndThemeColoursAtAnOpacity() throws {
        let d = try design(##"{"theme":{"colors":{"tint":"#FFD6E6"}},"content":[{"id":"h","type":"custom","component":"header","fullBleed":true},{"id":"p","type":"plans","selectedFill":"tint@0.6"}]}"##)
        XCTAssertEqual(d.theme.colors.tint, "#FFD6E6")
        XCTAssertEqual(try design("{}").theme.colors.tint, "#ECEBFE", "older designs get the default pastel")
        var theme = PaywallTheme(theme: d.theme)
        let pink = Color(paywallHex: "#FFD6E6")!
        XCTAssertEqual(theme.color("tint@0.6", "text"), pink.opacity(0.6))
        XCTAssertEqual(theme.color("tint@1", "text"), pink.opacity(1))
        let blue = Color(paywallHex: "#0000FF")!
        theme.overrides = ["tint": blue]
        XCTAssertEqual(theme.color("tint@0.6", "text"), blue.opacity(0.6), "the app's colour, at the design's opacity")
        XCTAssertEqual(theme.color("bogus@0.6", "text"), Color(paywallHex: "#111111"), "an unknown name falls back")
        guard case .custom(let header) = d.content[0].kind, case .plans(let plans) = d.content[1].kind else { return XCTFail("blocks") }
        XCTAssertTrue(header.fullBleed)
        XCTAssertEqual(plans.selectedFill, "tint@0.6")
        XCTAssertTrue(PaywallScreen.spansScreen(d.content[0]))
        XCTAssertFalse(PaywallScreen.isFullBleed(d.content[0]), "a custom view never runs under the status bar")
    }
}
