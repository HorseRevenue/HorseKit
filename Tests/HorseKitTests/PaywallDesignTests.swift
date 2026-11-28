import XCTest
@_spi(HorseKitUI) @testable import HorseKitCore

final class PaywallDesignTests: XCTestCase {
    /// The server's starter design as `GET /v1/paywalls/:id` sends it: defaults filled in, one table of strings.
    static let starter = """
    {"offeringId":"default","version":3,"locale":"en","design":{
      "schemaVersion":1,
      "theme":{"appearance":"light","colors":{"background":"#FFFFFF","text":"#111111","secondaryText":"#6B6B70","accent":"#5B5BF6","onAccent":"#FFFFFF","surface":"#F2F2F7","border":"#E2E2E8","selected":"accent","badge":"accent","onBadge":"#FFFFFF"},"font":{"design":"default"},"cornerRadius":16},
      "background":{"type":"color","color":"background"},
      "layout":{"spacing":16,"padding":20,"maxWidth":560},
      "content":[
        {"id":"title","type":"text","showIf":"always","text":"title","style":"largeTitle","weight":"bold","align":"center"},
        {"id":"features","type":"features","showIf":"always","style":"checklist","align":"leading","items":[{"icon":"checkmark.circle.fill","title":"feature1"}]},
        {"id":"space","type":"spacer","showIf":"always","height":16,"flexible":true}
      ],
      "footer":[
        {"id":"plans","type":"plans","showIf":"always","style":"list","packages":["$rc_annual","$rc_weekly"],"priceMode":"total","labels":{"title":"plan.title","price":"plan.price","priceCaption":"plan.caption"},"overrides":{"$rc_annual":{"badge":"best","compareAt":{"packageId":"$rc_weekly"}}},"showRadio":true},
        {"id":"cta","type":"cta","showIf":"always","text":{"default":"cta","trial":"cta.trial"},"subtitle":{"default":"cta.sub"},"height":56,"animation":"pulse"},
        {"id":"legal","type":"legal","showIf":"always","links":["restore","terms","privacy","close"],"labels":{"restore":"legal.restore"},"termsUrl":"https://x.app/terms","privacyUrl":"https://x.app/privacy"}
      ],
      "close":{"show":true,"position":"trailing","delaySeconds":3,"style":"icon","opacity":0.6},
      "behavior":{"dismissOnPurchase":true,"haptics":true,"successAnimation":"confetti","parentalGate":false,"nextPaywall":{"offeringId":"discounted","afterCloses":2}},
      "strings":{"title":"Unlock Pro","feature1":"Unlimited","plan.title":"{{product_name}}","plan.price":"{{price}}","plan.caption":"per {{period}}","best":"Save {{savings}}","cta":"Continue","cta.trial":"Start free trial","cta.sub":"Cancel anytime.","legal.restore":"Restore"}
    }}
    """

    private func decode(_ json: String) throws -> Paywall { try PaywallCache.decode(Data(json.utf8)) }

    func testTheServersDesignDecodes() throws {
        let p = try decode(Self.starter)
        XCTAssertEqual(p.offeringId, "default")
        XCTAssertEqual(p.version, 3)
        XCTAssertEqual(p.design.content.count, 3)
        XCTAssertEqual(p.design.footer.count, 3)
        XCTAssertEqual(p.design.close.delaySeconds, 3)
        XCTAssertEqual(p.design.behavior.nextPaywall, .init(offeringId: "discounted", afterCloses: 2))
        XCTAssertTrue(p.design.behavior.confettiOnSuccess)
        guard case .plans(let plans) = p.design.footer[0].kind else { return XCTFail("plans") }
        XCTAssertEqual(plans.packages, ["$rc_annual", "$rc_weekly"])
        XCTAssertEqual(plans.labels(for: "$rc_annual").badge, "best", "a package's own label")
        XCTAssertEqual(plans.labels(for: "$rc_annual").title, "plan.title", "the block's where it has none")
        XCTAssertNil(plans.labels(for: "$rc_weekly").badge)
        guard case .legal(let legal) = p.design.footer[2].kind else { return XCTFail("legal") }
        XCTAssertEqual(legal.links, [.restore, .terms, .privacy, .close])
        XCTAssertEqual(legal.labels[.restore], "legal.restore")
        guard case .cta(let cta) = p.design.footer[1].kind else { return XCTFail("cta") }
        XCTAssertEqual(cta.animation, .pulse)
    }

    func testANewerDashboardNeverBreaksAShippedApp() throws {
        let json = """
        {"offeringId":"o","version":1,"locale":"en","design":{
          "theme":{"appearance":"sepia","cornerRadius":"round"},
          "background":{"type":"hologram"},
          "content":[
            {"id":"a","type":"hologram","beams":3},
            {"id":"b","type":"text","text":"t","style":"gigantic","align":"justified","showIf":"onTuesdays","placements":["onboarding"]},
            {"id":"c","type":"text"},
            {"id":"d","type":"features","style":"spiral","items":[{"title":"f"},{"icon":"x"}]}
          ],
          "footer":[{"id":"e","type":"legal","links":["restore","fax"]}],
          "close":{"position":"middle"},
          "strings":{"t":"Hi"}
        }}
        """
        let d = try decode(json).design
        XCTAssertEqual(d.content.map(\.id), ["b", "d"], "the unknown block type and the text without its key are dropped, nothing else")
        XCTAssertEqual(d.theme.appearance, .light)
        XCTAssertEqual(d.theme.cornerRadius, 16)
        guard case .color(let c) = d.background else { return XCTFail("an unknown background is the theme's colour") }
        XCTAssertEqual(c, "background")
        guard case .text(let t) = d.content[0].kind else { return XCTFail() }
        XCTAssertEqual(t.style, .body)
        XCTAssertEqual(t.align, .center)
        XCTAssertEqual(d.content[0].showIf, .always)
        XCTAssertEqual(d.content[0].placements, ["onboarding"])
        guard case .features(let f) = d.content[1].kind else { return XCTFail() }
        XCTAssertEqual(f.style, .list)
        XCTAssertEqual(f.items.count, 1, "an item without a title is dropped, not the block")
        guard case .legal(let l) = d.footer[0].kind else { return XCTFail() }
        XCTAssertEqual(l.links, [.restore], "a link this SDK doesn't know is left out")
        XCTAssertEqual(d.close.position, .trailing)
        XCTAssertTrue(d.close.show)
        XCTAssertEqual(d.layout.padding, 20)
    }

    func testADesignForANewerSchemaIsRefused() {
        XCTAssertThrowsError(try decode(#"{"offeringId":"o","version":1,"locale":"en","design":{"schemaVersion":2}}"#)) { e in
            XCTAssertEqual(e as? PaywallError, .unsupportedSchema(2))
        }
    }

    func testTheDashboardsOwnDocumentTakesItsDefaultLanguage() throws {
        let d = try JSONDecoder().decode(PaywallDesign.self, from: Data(#"{"defaultLocale":"de","strings":{"en":{"t":"Hi"},"de":{"t":"Hallo"}}}"#.utf8))
        XCTAssertEqual(d.strings["t"], "Hallo")
    }

    func testOfferingsCarryTheirPaywallVersion() throws {
        let json = #"{"currentOfferingId":"a","placements":{},"products":{},"offerings":[{"identifier":"a","description":"A","metadata":{},"packages":[],"paywall":{"version":4}},{"identifier":"b","description":"B","metadata":{},"packages":[],"paywall":null},{"identifier":"c","description":"C","metadata":{},"packages":[]}]}"#
        let r = try JSONDecoder().decode(OfferingsResponse.self, from: Data(json.utf8))
        XCTAssertEqual(r.offerings[0].paywall?.version, 4)
        XCTAssertTrue(r.offerings[1].saysPaywall && r.offerings[1].paywall == nil, "null: the server says there is none")
        XCTAssertFalse(r.offerings[2].saysPaywall, "absent: an older server, so ask")
    }

    func testAssetURLsAreListedOnceEach() throws {
        let json = """
        {"background":{"type":"video","url":"https://cdn.x/bg.mp4","poster":"https://cdn.x/bg.jpg"},
         "content":[{"id":"m","type":"media","kind":"image","url":"https://cdn.x/hero.png"},{"id":"c","type":"carousel","images":["https://cdn.x/1.png","https://cdn.x/hero.png"]},
                    {"id":"f","type":"features","items":[{"icon":"https://cdn.x/i.png","title":"a"},{"icon":"sparkles","title":"b"}]}]}
        """
        let d = try JSONDecoder().decode(PaywallDesign.self, from: Data(json.utf8))
        XCTAssertEqual(d.assetURLs.map(\.lastPathComponent), ["bg.jpg", "bg.mp4", "hero.png", "1.png", "i.png"])
    }

    func testTheDiskCacheRoundTrips() throws {
        let cache = PaywallCache(apiKey: "pk_test_cache_\(UUID().uuidString.prefix(8))")
        defer { try? FileManager.default.removeItem(at: cache.directory) }
        let raw = try JSONSerialization.data(withJSONObject: (try JSONSerialization.jsonObject(with: Data(Self.starter.utf8))))
        cache.save("$rc.default", data: raw, locales: ["de-DE", "en"])
        let hit = try XCTUnwrap(cache.load("$rc.default"))
        XCTAssertEqual(hit.locales, ["de-DE", "en"])
        XCTAssertEqual(hit.paywall.version, 3)
        cache.remove("$rc.default")
        XCTAssertNil(cache.load("$rc.default"))
    }

    func testTheDiskCacheRemembersWhichSDKFetchedADesign() throws {
        let cache = PaywallCache(apiKey: "pk_test_winback_\(UUID().uuidString.prefix(8))")
        defer { try? FileManager.default.removeItem(at: cache.directory) }
        let raw = Data(#"{"offeringId":"default","version":2,"locale":"en","design":{}}"#.utf8)
        cache.save("default", data: raw, locales: ["en"])
        XCTAssertEqual(cache.load("default")?.sdkVersion, HorseAPI.sdkVersion)
        cache.save("default", data: raw, locales: ["en"], sdkVersion: "1.7.0")
        XCTAssertEqual(cache.load("default")?.sdkVersion, "1.7.0")
        // A copy an older build wrote, before the SDK was recorded: asked for again when online.
        try FileManager.default.createDirectory(at: cache.directory, withIntermediateDirectories: true)
        try JSONSerialization.data(withJSONObject: ["locales": ["en"], "paywall": try JSONSerialization.jsonObject(with: raw)]).write(to: cache.directory.appendingPathComponent("o_old.json"))
        let old = try XCTUnwrap(cache.load("old"))
        XCTAssertNil(old.sdkVersion)
        XCTAssertEqual(old.paywall.version, 2, "still there for offline")
    }

    // MARK: Closes and timers

    func testTheNthCloseOpensTheNextPaywallAndStartsAgain() {
        let next = PaywallDesign.Behavior.NextPaywall(offeringId: "discounted", afterCloses: 2)
        var count = 0
        var opened: [Bool] = []
        for _ in 0..<5 { let r = PaywallMemory.afterClose(count: count, next: next); count = r.count; opened.append(r.openNext) }
        XCTAssertEqual(opened, [false, true, false, true, false])
        XCTAssertFalse(PaywallMemory.afterClose(count: 9, next: nil).openNext, "no next paywall: closing closes")
    }

    func testMemoryKeepsClosesAndTimersPerOffering() {
        let defaults = UserDefaults(suiteName: "paywall-memory-\(UUID().uuidString)")!
        let m = PaywallMemory(defaults: defaults, namespace: "test")
        let next = PaywallDesign.Behavior.NextPaywall(offeringId: "b", afterCloses: 1)
        XCTAssertTrue(m.recordClose("a", next: next))
        XCTAssertFalse(m.recordClose("other", next: nil))
        XCTAssertEqual(m.closes("other"), 1)
        let first = Date(timeIntervalSince1970: 1_000)
        XCTAssertEqual(m.timerStart(offeringId: "a", blockId: "banner", now: first), first)
        XCTAssertEqual(m.timerStart(offeringId: "a", blockId: "banner", now: first.addingTimeInterval(500)), first, "the countdown doesn't restart on the next visit")
        XCTAssertNotEqual(m.timerStart(offeringId: "a", blockId: "other", now: first.addingTimeInterval(500)), first)
        XCTAssertTrue(defaults.dictionaryRepresentation().keys.contains { $0.hasPrefix("tally.test.paywall.") })
    }
}
