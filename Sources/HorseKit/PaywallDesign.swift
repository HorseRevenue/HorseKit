import Foundation

// MARK: - A paywall design, as the dashboard made it
//
// Mirrors the server's schema (Tally `server/src/core/paywallDesign.ts`). Decoding is lenient on
// purpose, because a design is written by a newer dashboard than the SDK in a shipped app: a block
// type this SDK doesn't know is skipped, an enum value it doesn't know takes its default, and a
// missing field takes the default the server would have given it. Only what a block cannot be drawn
// without (a text's key, a media's URL) makes that one block drop out — never the paywall.

/// A published paywall for one offering, in the language the server chose for this device.
public struct Paywall: Decodable, Sendable {
    public let offeringId: String
    /// Goes up on every publish; the cache is keyed by it.
    public let version: Int
    /// The language of `design.strings` ("de", "pt-BR"); also the language `{{period}}` and other
    /// generated words are written in.
    public let locale: String
    /// The unpublished draft (`paywall(for:draft: true)`), never cached.
    public let isDraft: Bool
    public let design: PaywallDesign

    enum CodingKeys: String, CodingKey { case offeringId, version, locale, draft, design }

    public init(offeringId: String, version: Int = 0, locale: String = "en", isDraft: Bool = false, design: PaywallDesign) {
        self.offeringId = offeringId; self.version = version; self.locale = locale; self.isDraft = isDraft; self.design = design
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        offeringId = try c.decode(String.self, forKey: .offeringId)
        version = c.lenient(.version, 0)
        locale = c.lenient(.locale, "en")
        isDraft = c.lenient(.draft, false)
        design = try c.decode(PaywallDesign.self, forKey: .design)
    }
}

/// Why `paywall(for:)` has nothing to show.
public enum PaywallError: Error, LocalizedError, Sendable, Equatable {
    /// The offering has no published design: show the app's own paywall.
    case notFound(offeringId: String)
    /// The design needs a newer HorseKit than this one.
    case unsupportedSchema(Int)
    /// No offering to show (no current offering, or the placement names none).
    case noOffering

    public var errorDescription: String? {
        switch self {
        case .notFound(let id): return "The offering \(id) has no published paywall design"
        case .unsupportedSchema(let v): return "This paywall design (schema \(v)) needs a newer HorseKit"
        case .noOffering: return "There is no offering to show"
        }
    }
}

/// A colour: `#RRGGBB`, `#RRGGBBAA`, or the name of a theme colour ("accent").
public typealias PaywallColor = String

public struct PaywallDesign: Decodable, Sendable {
    /// The schema this SDK draws. A design with a higher number is refused rather than drawn wrong.
    public static let supportedSchemaVersion = 1

    public var schemaVersion: Int
    public var theme: Theme
    public var background: Background
    public var layout: Layout
    /// Scrolls.
    public var content: [PaywallBlock]
    /// Pinned to the bottom: plans, the button, the legal links.
    public var footer: [PaywallBlock]
    public var close: Close
    public var behavior: Behavior
    /// key → text, in `Paywall.locale`.
    public var strings: [String: String]

    enum CodingKeys: String, CodingKey { case schemaVersion, theme, background, layout, content, footer, close, behavior, strings, defaultLocale }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        schemaVersion = c.lenient(.schemaVersion, 1)
        theme = c.lenient(.theme, Theme())
        background = c.lenient(.background, .color(color: "background"))
        layout = c.lenient(.layout, Layout())
        content = c.lenientBlocks(.content)
        footer = c.lenientBlocks(.footer)
        close = c.lenient(.close, Close())
        behavior = c.lenient(.behavior, Behavior())
        // The SDK route sends one flat table. The dashboard's own document (a preview, a test) has
        // a table per locale: take its default locale's.
        if let flat = try? c.decodeIfPresent([String: String].self, forKey: .strings) {
            strings = flat
        } else if let tables = try? c.decodeIfPresent([String: [String: String]].self, forKey: .strings) {
            let def = c.lenient(.defaultLocale, "en")
            strings = tables[def] ?? tables.values.first ?? [:]
        } else {
            strings = [:]
        }
    }

    public struct Theme: Decodable, Sendable {
        public enum Appearance: String, Decodable, Sendable { case light, dark }
        public enum FontDesign: String, Decodable, Sendable { case `default`, rounded, serif, monospaced }
        public var appearance: Appearance = .light
        public var colors: Colors = Colors()
        /// A font the app bundles; nil = the system font in `fontDesign`.
        public var fontFamily: String?
        public var fontDesign: FontDesign = .default
        public var cornerRadius: Double = 16

        public init() {}
        enum CodingKeys: String, CodingKey { case appearance, colors, font, cornerRadius }
        enum FontKeys: String, CodingKey { case family, design }
        public init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            appearance = c.lenient(.appearance, .light)
            colors = c.lenient(.colors, Colors())
            cornerRadius = c.lenient(.cornerRadius, 16)
            if let f = try? c.nestedContainer(keyedBy: FontKeys.self, forKey: .font) {
                fontFamily = f.lenient(.family)
                fontDesign = f.lenient(.design, .default)
            }
        }
    }

    /// The theme's palette. Each may itself name another theme colour ("selected": "accent").
    public struct Colors: Decodable, Sendable {
        public var background: PaywallColor = "#FFFFFF"
        public var text: PaywallColor = "#111111"
        public var secondaryText: PaywallColor = "#6B6B70"
        public var accent: PaywallColor = "#5B5BF6"
        public var onAccent: PaywallColor = "#FFFFFF"
        public var surface: PaywallColor = "#F2F2F7"
        public var border: PaywallColor = "#E2E2E8"
        public var selected: PaywallColor = "accent"
        public var badge: PaywallColor = "accent"
        public var onBadge: PaywallColor = "#FFFFFF"
        /// A pastel of the accent: icon circles, the selected plan's fill.
        public var tint: PaywallColor = "#ECEBFE"

        public init() {}
        enum CodingKeys: String, CodingKey { case background, text, secondaryText, accent, onAccent, surface, border, selected, badge, onBadge, tint }
        public init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            let d = Colors()
            background = c.lenient(.background, d.background); text = c.lenient(.text, d.text)
            secondaryText = c.lenient(.secondaryText, d.secondaryText); accent = c.lenient(.accent, d.accent)
            onAccent = c.lenient(.onAccent, d.onAccent); surface = c.lenient(.surface, d.surface)
            border = c.lenient(.border, d.border); selected = c.lenient(.selected, d.selected)
            badge = c.lenient(.badge, d.badge); onBadge = c.lenient(.onBadge, d.onBadge)
            tint = c.lenient(.tint, d.tint)
        }

        /// A theme colour by name (nil for anything else).
        public subscript(name: String) -> PaywallColor? {
            switch name {
            case "background": return background
            case "text": return text
            case "secondaryText": return secondaryText
            case "accent": return accent
            case "onAccent": return onAccent
            case "surface": return surface
            case "border": return border
            case "selected": return selected
            case "badge": return badge
            case "onBadge": return onBadge
            case "tint": return tint
            default: return nil
            }
        }
    }

    public struct Gradient: Decodable, Sendable {
        public var colors: [PaywallColor]
        /// Degrees; 180 = top to bottom (CSS's convention, which the dashboard previews with).
        public var angle: Double
        enum CodingKeys: String, CodingKey { case colors, angle }
        public init(colors: [PaywallColor], angle: Double = 180) { self.colors = colors; self.angle = angle }
        public init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            colors = try c.decode([PaywallColor].self, forKey: .colors)
            angle = c.lenient(.angle, 180)
        }
    }

    /// A colour, or a gradient when there is one (it wins).
    public struct Fill: Decodable, Sendable {
        public var color: PaywallColor?
        public var gradient: Gradient?
        public init(color: PaywallColor? = nil, gradient: Gradient? = nil) { self.color = color; self.gradient = gradient }
        enum CodingKeys: String, CodingKey { case color, gradient }
        public init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            color = c.lenient(.color)
            gradient = c.lenient(.gradient)
        }
    }

    public struct Overlay: Decodable, Sendable {
        public enum Fade: String, Decodable, Sendable { case none, top, bottom }
        public var color: PaywallColor = "#000000"
        public var opacity: Double = 0.35
        public var fade: Fade = .none
        enum CodingKeys: String, CodingKey { case color, opacity, fade }
        public init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            color = c.lenient(.color, "#000000"); opacity = c.lenient(.opacity, 0.35); fade = c.lenient(.fade, .none)
        }
    }

    public enum Background: Decodable, Sendable {
        case color(color: PaywallColor)
        case gradient(Gradient)
        case image(url: URL, fill: Bool, overlay: Overlay?)
        case video(url: URL, poster: URL?, overlay: Overlay?)
        case custom(component: String, props: [String: JSONValue])

        enum CodingKeys: String, CodingKey { case type, color, colors, angle, url, fit, overlay, poster, component, props }
        public init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            switch c.lenient(.type, "color") {
            case "gradient": self = .gradient(Gradient(colors: try c.decode([PaywallColor].self, forKey: .colors), angle: c.lenient(.angle, 180)))
            case "image": self = .image(url: try c.decode(URL.self, forKey: .url), fill: c.lenient(.fit, "fill") != "fit", overlay: c.lenient(.overlay))
            case "video": self = .video(url: try c.decode(URL.self, forKey: .url), poster: c.lenient(.poster), overlay: c.lenient(.overlay))
            case "custom": self = .custom(component: try c.decode(String.self, forKey: .component), props: c.lenient(.props, [:]))
            default: self = .color(color: c.lenient(.color, "background"))
            }
        }
    }

    public struct Layout: Decodable, Sendable {
        public var spacing: Double = 16
        public var padding: Double = 20
        public var maxWidth: Double = 560
        /// Behind the footer, edge to edge; nil = the page's background shows through.
        public var footerBackground: PaywallColor?
        /// A hairline along the footer's top edge.
        public var footerDivider = false
        /// On a wide screen (an iPad on its side, a Mac window): the page in a centred column
        /// over the background, or beside it, the background filling the other half.
        public enum Wide: String, Decodable, Sendable { case column, split }
        public var wide: Wide = .column
        public init() {}
        enum CodingKeys: String, CodingKey { case spacing, padding, maxWidth, footerBackground, footerDivider, wide }
        public init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            spacing = c.lenient(.spacing, 16); padding = c.lenient(.padding, 20); maxWidth = c.lenient(.maxWidth, 560)
            footerBackground = c.lenient(.footerBackground); footerDivider = c.lenient(.footerDivider, false)
            wide = c.lenient(.wide, .column)
        }
    }

    public struct Close: Decodable, Sendable {
        public enum Position: String, Decodable, Sendable { case leading, trailing }
        public enum Style: String, Decodable, Sendable { case icon, text }
        public var show = true
        public var position: Position = .trailing
        public var delaySeconds: Double = 0
        public var style: Style = .icon
        public var label: String?
        public var color: PaywallColor?
        public var opacity: Double = 0.6
        public init() {}
        enum CodingKeys: String, CodingKey { case show, position, delaySeconds, style, label, color, opacity }
        public init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            show = c.lenient(.show, true); position = c.lenient(.position, .trailing); delaySeconds = c.lenient(.delaySeconds, 0)
            style = c.lenient(.style, .icon); label = c.lenient(.label); color = c.lenient(.color); opacity = c.lenient(.opacity, 0.6)
        }
    }

    public struct Behavior: Decodable, Sendable {
        public struct NextPaywall: Decodable, Sendable, Equatable {
            public var offeringId: String
            public var afterCloses: Int
            public init(offeringId: String, afterCloses: Int = 1) { self.offeringId = offeringId; self.afterCloses = afterCloses }
            enum CodingKeys: String, CodingKey { case offeringId, afterCloses }
            public init(from decoder: Decoder) throws {
                let c = try decoder.container(keyedBy: CodingKeys.self)
                offeringId = try c.decode(String.self, forKey: .offeringId)
                afterCloses = max(1, c.lenient(.afterCloses, 1))
            }
        }
        public var selectedPackage: String?
        public var dismissOnPurchase = true
        public var nextPaywall: NextPaywall?
        public var haptics = true
        /// Played after a purchase, before the paywall goes away.
        public var confettiOnSuccess = false
        /// Kids apps (App Review 1.3): a grown-up's challenge before buying, restoring or opening a link.
        public var parentalGate = false
        /// Sell Apple's win-back offers (iOS 18): a plan with one that this person can redeem shows
        /// its `winBack` texts and is bought with the offer. Off, the paywall is as it always was.
        public var winBackOffers = false
        public init() {}
        enum CodingKeys: String, CodingKey { case selectedPackage, dismissOnPurchase, nextPaywall, haptics, successAnimation, parentalGate, winBackOffers }
        public init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            selectedPackage = c.lenient(.selectedPackage); dismissOnPurchase = c.lenient(.dismissOnPurchase, true)
            nextPaywall = c.lenient(.nextPaywall); haptics = c.lenient(.haptics, true)
            confettiOnSuccess = c.lenient(.successAnimation, "none") == "confetti"; parentalGate = c.lenient(.parentalGate, false)
            winBackOffers = c.lenient(.winBackOffers, false)
        }
    }
}

// MARK: - Blocks

/// When a block shows, judged on the selected package. `winBack`: it has a win-back offer this
/// person can redeem, on a paywall that sells them (`Behavior.winBackOffers`).
public enum PaywallCondition: String, Decodable, Sendable { case always, trial, noTrial, intro, winBack, subscription, lifetime }

/// One block of the design: what every block has, and what kind it is.
public struct PaywallBlock: Decodable, Sendable, Identifiable {
    public let id: String
    public let showIf: PaywallCondition
    /// Extra space above the block (may be negative, to overlap the block before).
    public let marginTop: Double
    /// Drawn only when the paywall was opened from one of these placements; nil = always.
    public let placements: [String]?
    public let kind: Kind

    public enum Kind: Sendable {
        case text(Text)
        case media(Media)
        case features(Features)
        case plans(Plans)
        case trialToggle(TrialToggle)
        case cta(CTA)
        case legal(Legal)
        case reviews(Reviews)
        case carousel(Carousel)
        case comparison(Comparison)
        case banner(Banner)
        case spacer(Spacer)
        case custom(Custom)
    }

    enum CodingKeys: String, CodingKey { case id, type, showIf, marginTop, hidden, placements }

    /// A type this SDK doesn't know, so arrays of blocks can skip it.
    struct UnknownType: Error { let type: String }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        showIf = c.lenient(.showIf, .always)
        marginTop = c.lenient(.marginTop, 0)
        placements = c.lenient(.placements)
        let type = try c.decode(String.self, forKey: .type)
        switch type {
        case "text": kind = .text(try Text(from: decoder))
        case "media": kind = .media(try Media(from: decoder))
        case "features": kind = .features(try Features(from: decoder))
        case "plans": kind = .plans(try Plans(from: decoder))
        case "trialToggle": kind = .trialToggle(try TrialToggle(from: decoder))
        case "cta": kind = .cta(try CTA(from: decoder))
        case "legal": kind = .legal(try Legal(from: decoder))
        case "reviews": kind = .reviews(try Reviews(from: decoder))
        case "carousel": kind = .carousel(try Carousel(from: decoder))
        case "comparison": kind = .comparison(try Comparison(from: decoder))
        case "banner": kind = .banner(try Banner(from: decoder))
        case "spacer": kind = .spacer(try Spacer(from: decoder))
        case "custom": kind = .custom(try Custom(from: decoder))
        default: throw UnknownType(type: type)
        }
    }

    public enum TextStyle: String, Decodable, Sendable { case largeTitle, title, title2, title3, headline, body, callout, subheadline, footnote, caption }
    public enum Weight: String, Decodable, Sendable { case regular, medium, semibold, bold, heavy, black }
    public enum Alignment: String, Decodable, Sendable { case leading, center, trailing }

    /// A size and weight of the design's own where a block otherwise has fixed type: the button
    /// "in 18 pt bold", a badge in 14 pt. Either may be missing; what is keeps the block's own.
    public struct FontSpec: Decodable, Sendable, Equatable {
        /// Points.
        public var size: Double?
        public var weight: Weight?
        public init(size: Double? = nil, weight: Weight? = nil) { self.size = size; self.weight = weight }
        enum CodingKeys: String, CodingKey { case size, weight }
        public init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            size = (c.lenient(.size) as Double?).flatMap { $0 > 0 ? $0 : nil }; weight = c.lenient(.weight)
        }
    }

    public struct Text: Decodable, Sendable {
        public var text: String
        public var style: TextStyle
        public var weight: Weight?
        public var align: Alignment
        public var color: PaywallColor?
        public var emphasisColor: PaywallColor?
        /// This text in another design than the theme's (a serif headline over rounded text).
        public var font: PaywallDesign.Theme.FontDesign?
        /// Before the text, on its first line.
        public var icon: String?
        public var iconColor: PaywallColor?
        enum CodingKeys: String, CodingKey { case text, style, weight, align, color, emphasisColor, font, icon, iconColor }
        public init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            text = try c.decode(String.self, forKey: .text)
            style = c.lenient(.style, .body); weight = c.lenient(.weight); align = c.lenient(.align, .center)
            color = c.lenient(.color); emphasisColor = c.lenient(.emphasisColor)
            font = c.lenient(.font); icon = c.lenient(.icon); iconColor = c.lenient(.iconColor)
        }
    }

    public struct Media: Decodable, Sendable {
        public enum Kind: String, Decodable, Sendable { case image, video }
        public var kind: Kind
        public var url: URL
        public var poster: URL?
        public var height: Double
        public var aspectRatio: Double?
        public var fill: Bool
        public var cornerRadius: Double
        public var fullBleed: Bool
        public var fade: Bool
        public var loop: Bool
        public var alt: String?
        enum CodingKeys: String, CodingKey { case kind, url, poster, height, aspectRatio, fit, cornerRadius, fullBleed, fade, loop, alt }
        public init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            kind = c.lenient(.kind, .image); url = try c.decode(URL.self, forKey: .url); poster = c.lenient(.poster)
            height = c.lenient(.height, 260); aspectRatio = c.lenient(.aspectRatio); fill = c.lenient(.fit, "fill") != "fit"
            cornerRadius = c.lenient(.cornerRadius, 0); fullBleed = c.lenient(.fullBleed, false); fade = c.lenient(.fade, false)
            loop = c.lenient(.loop, true); alt = c.lenient(.alt)
        }
    }

    public struct Features: Decodable, Sendable {
        /// timeline: a trial's steps ("Today", "Day 5: a reminder", "Day 7: billed") joined by a line.
        public enum Style: String, Decodable, Sendable { case list, checklist, grid, timeline }
        public enum Align: String, Decodable, Sendable { case leading, center }
        public struct Item: Decodable, Sendable {
            /// An SF Symbol name, an emoji, or an image URL.
            public var icon: String?
            public var title: String
            public var subtitle: String?
            enum CodingKeys: String, CodingKey { case icon, title, subtitle }
            public init(from decoder: Decoder) throws {
                let c = try decoder.container(keyedBy: CodingKeys.self)
                icon = c.lenient(.icon); title = try c.decode(String.self, forKey: .title); subtitle = c.lenient(.subtitle)
            }
        }
        public var items: [Item]
        public var style: Style
        public var iconColor: PaywallColor?
        /// A circle of this colour behind each icon.
        public var iconBackground: PaywallColor?
        public var align: Align
        enum CodingKeys: String, CodingKey { case items, style, iconColor, iconBackground, align }
        public init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            items = c.lenientArray(.items); style = c.lenient(.style, .list); iconColor = c.lenient(.iconColor)
            iconBackground = c.lenient(.iconBackground); align = c.lenient(.align, .leading)
        }
    }

    /// A plan's words while it has an offer the user can take (`PlanLabels.trial` / `.intro` / `.winBack`).
    public struct PlanTexts: Decodable, Sendable, Equatable {
        public var title: String?
        public var subtitle: String?
        public var price: String?
        public var priceCaption: String?
        public var badge: String?
        public var badgeColor: PaywallColor?
        public init(title: String? = nil, subtitle: String? = nil, price: String? = nil, priceCaption: String? = nil, badge: String? = nil, badgeColor: PaywallColor? = nil) {
            self.title = title; self.subtitle = subtitle; self.price = price; self.priceCaption = priceCaption; self.badge = badge; self.badgeColor = badgeColor
        }
        enum CodingKeys: String, CodingKey { case title, subtitle, price, priceCaption, badge, badgeColor }
        public init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            title = c.lenient(.title); subtitle = c.lenient(.subtitle); price = c.lenient(.price); priceCaption = c.lenient(.priceCaption)
            badge = c.lenient(.badge); badgeColor = c.lenient(.badgeColor)
        }
    }

    public struct PlanLabels: Decodable, Sendable, Equatable {
        public struct CompareAt: Decodable, Sendable, Equatable {
            public var multiplier: Double?
            public var packageId: String?
            public init(multiplier: Double? = nil, packageId: String? = nil) { self.multiplier = multiplier; self.packageId = packageId }
            enum CodingKeys: String, CodingKey { case multiplier, packageId }
            public init(from decoder: Decoder) throws {
                let c = try decoder.container(keyedBy: CodingKeys.self)
                multiplier = c.lenient(.multiplier); packageId = c.lenient(.packageId)
            }
        }
        public var title: String?
        public var subtitle: String?
        public var price: String?
        public var priceCaption: String?
        public var badge: String?
        public var badgeColor: PaywallColor?
        public var compareAt: CompareAt?
        /// In place of the above, field by field, while the plan has a free trial / a paid
        /// introductory price / a win-back offer the user can still take. Never shown to someone
        /// who can't.
        public var trial: PlanTexts?
        public var intro: PlanTexts?
        public var winBack: PlanTexts?
        public init() {}
        enum CodingKeys: String, CodingKey { case title, subtitle, price, priceCaption, badge, badgeColor, compareAt, trial, intro, winBack }
        public init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            title = c.lenient(.title); subtitle = c.lenient(.subtitle); price = c.lenient(.price); priceCaption = c.lenient(.priceCaption)
            badge = c.lenient(.badge); badgeColor = c.lenient(.badgeColor); compareAt = c.lenient(.compareAt)
            trial = c.lenient(.trial); intro = c.lenient(.intro); winBack = c.lenient(.winBack)
        }
        /// These labels, with `other`'s wherever it has some (a package's own over the block's).
        public func overlaid(by other: PlanLabels?) -> PlanLabels {
            guard let o = other else { return self }
            var r = self.overlaid(by: PlanTexts(title: o.title, subtitle: o.subtitle, price: o.price, priceCaption: o.priceCaption, badge: o.badge, badgeColor: o.badgeColor))
            r.compareAt = o.compareAt ?? compareAt
            r.trial = Self.merge(trial, o.trial)
            r.intro = Self.merge(intro, o.intro)
            r.winBack = Self.merge(winBack, o.winBack)
            return r
        }
        /// These labels with an offer's texts wherever it has some.
        public func overlaid(by t: PlanTexts?) -> PlanLabels {
            guard let t else { return self }
            var r = self
            r.title = t.title ?? title; r.subtitle = t.subtitle ?? subtitle; r.price = t.price ?? price
            r.priceCaption = t.priceCaption ?? priceCaption; r.badge = t.badge ?? badge; r.badgeColor = t.badgeColor ?? badgeColor
            return r
        }
        static func merge(_ a: PlanTexts?, _ b: PlanTexts?) -> PlanTexts? {
            guard let b else { return a }
            guard let a else { return b }
            return PlanTexts(title: b.title ?? a.title, subtitle: b.subtitle ?? a.subtitle, price: b.price ?? a.price, priceCaption: b.priceCaption ?? a.priceCaption, badge: b.badge ?? a.badge, badgeColor: b.badgeColor ?? a.badgeColor)
        }
    }

    public struct Plans: Decodable, Sendable {
        public enum Style: String, Decodable, Sendable { case list, cards, compact, single }
        public enum PriceMode: String, Decodable, Sendable { case total, perDay, perWeek, perMonth, perYear }
        public var style: Style
        public var packages: [String]?
        public var priceMode: PriceMode
        /// split: the name on the left, the price on the right · stacked: name, price and the line
        /// under it, one under another on the left.
        public enum Layout: String, Decodable, Sendable { case split, stacked }
        /// edge: riding the card's top edge, half above it · inline: a capsule right after the
        /// plan's name, on its line, with no room kept above the card. Rows only; cards keep the
        /// edge.
        public enum BadgePosition: String, Decodable, Sendable { case edge, inline }
        public var labels: PlanLabels
        public var overrides: [String: PlanLabels]
        public var showRadio: Bool
        public var layout: Layout
        public var titleColor: PaywallColor?
        /// The selected plan's background; nil = the selected colour at 8%.
        public var selectedFill: PaywallColor?
        public var badgePosition: BadgePosition
        /// The badge's type; nil = 11 pt heavy.
        public var badgeFont: FontSpec?
        enum CodingKeys: String, CodingKey { case style, packages, priceMode, labels, overrides, showRadio, layout, titleColor, selectedFill, badgePosition, badgeFont }
        public init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            style = c.lenient(.style, .list); packages = c.lenient(.packages); priceMode = c.lenient(.priceMode, .total)
            labels = c.lenient(.labels, PlanLabels()); overrides = c.lenient(.overrides, [:]); showRadio = c.lenient(.showRadio, true)
            layout = c.lenient(.layout, .split); titleColor = c.lenient(.titleColor); selectedFill = c.lenient(.selectedFill)
            badgePosition = c.lenient(.badgePosition, .edge); badgeFont = c.lenient(.badgeFont)
        }
        /// The labels `packageId` is drawn with, ignoring offers.
        public func labels(for packageId: String) -> PlanLabels { labels.overlaid(by: overrides[packageId]) }
        /// The labels `packageId` is drawn with while it has `offer` for this user: the block's and
        /// the package's own, then the offer's texts — the package's own over the block's again.
        public func labels(for packageId: String, offer: PaywallOfferState) -> PlanLabels {
            let base = labels(for: packageId)
            switch offer {
            case .trial: return base.overlaid(by: base.trial)
            case .intro: return base.overlaid(by: base.intro)
            case .winBack: return base.overlaid(by: base.winBack)
            case .none: return base
            }
        }
    }

    public struct TrialToggle: Decodable, Sendable {
        public var label: String
        public var labelOn: String?
        public var onPackage: String
        public var offPackage: String
        enum CodingKeys: String, CodingKey { case label, labelOn, onPackage, offPackage }
        public init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            label = try c.decode(String.self, forKey: .label); labelOn = c.lenient(.labelOn)
            onPackage = try c.decode(String.self, forKey: .onPackage); offPackage = try c.decode(String.self, forKey: .offPackage)
        }
    }

    /// A text that changes with the selected package.
    public struct Variants: Decodable, Sendable, Equatable {
        public var `default`: String
        public var trial: String?
        public var intro: String?
        public var lifetime: String?
        /// While the selected plan has a win-back offer this person can redeem.
        public var winBack: String?
        public init(default d: String, trial: String? = nil, intro: String? = nil, lifetime: String? = nil, winBack: String? = nil) { self.default = d; self.trial = trial; self.intro = intro; self.lifetime = lifetime; self.winBack = winBack }
        enum CodingKeys: String, CodingKey { case `default`, trial, intro, lifetime, winBack }
        public init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            self.default = try c.decode(String.self, forKey: .default)
            trial = c.lenient(.trial); intro = c.lenient(.intro); lifetime = c.lenient(.lifetime); winBack = c.lenient(.winBack)
        }
    }

    public struct CTA: Decodable, Sendable {
        public enum Animation: String, Decodable, Sendable { case none, pulse, shine, bounce }
        public var text: Variants
        public var subtitle: Variants?
        public var fill: PaywallDesign.Fill?
        public var textColor: PaywallColor?
        public var height: Double
        public var cornerRadius: Double?
        public var animation: Animation
        /// After the text ("arrow.right").
        public var icon: String?
        /// Before the line under the button ("checkmark.shield.fill").
        public var subtitleIcon: String?
        public var subtitleIconColor: PaywallColor?
        /// The text's size and weight; nil = the headline style, semibold.
        public var font: PaywallBlock.FontSpec?
        enum CodingKeys: String, CodingKey { case text, subtitle, fill, textColor, height, cornerRadius, animation, icon, subtitleIcon, subtitleIconColor, font }
        public init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            text = try c.decode(Variants.self, forKey: .text); subtitle = c.lenient(.subtitle); fill = c.lenient(.fill)
            textColor = c.lenient(.textColor); height = c.lenient(.height, 56); cornerRadius = c.lenient(.cornerRadius); animation = c.lenient(.animation, .none)
            icon = c.lenient(.icon); subtitleIcon = c.lenient(.subtitleIcon); subtitleIconColor = c.lenient(.subtitleIconColor)
            font = c.lenient(.font)
        }
    }

    public struct Legal: Decodable, Sendable {
        /// `close` is a "Not now" link that dismisses, for designs that hide the ✕.
        public enum Link: String, Decodable, Sendable { case restore, terms, privacy, redeem, manage, close }
        public var links: [Link]
        public var labels: [Link: String]
        public var termsURL: URL?
        public var privacyURL: URL?
        public var disclosure: String?
        /// Before the links, in the same row ("Secured with Apple"): a text key, not a link.
        public var note: String?
        public var noteIcon: String?
        public var color: PaywallColor?
        enum CodingKeys: String, CodingKey { case links, labels, termsUrl, privacyUrl, disclosure, note, noteIcon, color }
        public init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            // A link this SDK doesn't know is left out, not the block.
            links = c.lenient(.links, [String]()).compactMap(Link.init(rawValue:))
            let raw: [String: String] = c.lenient(.labels, [:])
            labels = Dictionary(uniqueKeysWithValues: raw.compactMap { k, v in Link(rawValue: k).map { ($0, v) } })
            termsURL = c.lenient(.termsUrl); privacyURL = c.lenient(.privacyUrl); disclosure = c.lenient(.disclosure); color = c.lenient(.color)
            note = c.lenient(.note); noteIcon = c.lenient(.noteIcon)
        }
    }

    public struct Reviews: Decodable, Sendable {
        public enum Style: String, Decodable, Sendable { case carousel, stack }
        public struct Item: Decodable, Sendable {
            public var quote: String
            public var author: String?
            public var stars: Int
            enum CodingKeys: String, CodingKey { case quote, author, stars }
            public init(from decoder: Decoder) throws {
                let c = try decoder.container(keyedBy: CodingKeys.self)
                quote = try c.decode(String.self, forKey: .quote); author = c.lenient(.author); stars = min(5, max(1, c.lenient(.stars, 5)))
            }
        }
        public var rating: Double?
        public var ratingText: String?
        public var items: [Item]
        public var style: Style
        public var starColor: PaywallColor?
        enum CodingKeys: String, CodingKey { case rating, ratingText, items, style, starColor }
        public init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            rating = c.lenient(.rating); ratingText = c.lenient(.ratingText); items = c.lenientArray(.items)
            style = c.lenient(.style, .carousel); starColor = c.lenient(.starColor)
        }
    }

    public struct Carousel: Decodable, Sendable {
        public enum Style: String, Decodable, Sendable { case paged, marquee }
        public var images: [URL]
        public var height: Double
        public var cornerRadius: Double
        public var style: Style
        public var autoAdvanceSeconds: Double
        enum CodingKeys: String, CodingKey { case images, height, cornerRadius, style, autoAdvanceSeconds }
        public init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            images = c.lenientArray(.images); height = c.lenient(.height, 220); cornerRadius = c.lenient(.cornerRadius, 16)
            style = c.lenient(.style, .paged); autoAdvanceSeconds = c.lenient(.autoAdvanceSeconds, 3)
        }
    }

    public struct Comparison: Decodable, Sendable {
        /// A cell: a check (true) / a cross (false), or a key into the strings.
        public enum Value: Decodable, Sendable, Equatable {
            case check(Bool), text(String)
            public init(from decoder: Decoder) throws {
                let c = try decoder.singleValueContainer()
                if let b = try? c.decode(Bool.self) { self = .check(b) } else { self = .text(try c.decode(String.self)) }
            }
        }
        public struct Row: Decodable, Sendable {
            public var label: String
            public var values: [Value]
            enum CodingKeys: String, CodingKey { case label, values }
            public init(from decoder: Decoder) throws {
                let c = try decoder.container(keyedBy: CodingKeys.self)
                label = try c.decode(String.self, forKey: .label); values = c.lenientArray(.values)
            }
        }
        public var columns: [String]
        public var rows: [Row]
        public var highlightColumn: Int?
        enum CodingKeys: String, CodingKey { case columns, rows, highlightColumn }
        public init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            columns = c.lenient(.columns, []); rows = c.lenientArray(.rows); highlightColumn = c.lenient(.highlightColumn)
        }
    }

    public struct Banner: Decodable, Sendable {
        public enum Style: String, Decodable, Sendable { case bar, pill }
        public struct Timer: Decodable, Sendable {
            public var minutes: Int
            /// true: the banner goes when the time is up; false: it stays at 00:00:00.
            public var hideWhenExpired: Bool
            enum CodingKeys: String, CodingKey { case minutes, whenExpired }
            public init(from decoder: Decoder) throws {
                let c = try decoder.container(keyedBy: CodingKeys.self)
                minutes = max(1, try c.decode(Int.self, forKey: .minutes)); hideWhenExpired = c.lenient(.whenExpired, "hide") != "keep"
            }
        }
        public var text: String
        public var icon: String?
        public var style: Style
        public var fill: PaywallDesign.Fill?
        public var textColor: PaywallColor?
        public var timer: Timer?
        enum CodingKeys: String, CodingKey { case text, icon, style, fill, textColor, timer }
        public init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            text = try c.decode(String.self, forKey: .text); icon = c.lenient(.icon); style = c.lenient(.style, .bar)
            fill = c.lenient(.fill); textColor = c.lenient(.textColor); timer = c.lenient(.timer)
        }
    }

    public struct Spacer: Decodable, Sendable {
        public var height: Double
        public var flexible: Bool
        enum CodingKeys: String, CodingKey { case height, flexible }
        public init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            height = c.lenient(.height, 16); flexible = c.lenient(.flexible, false)
        }
    }

    public struct Custom: Decodable, Sendable {
        public var component: String
        public var height: Double?
        /// Edge to edge, ignoring the side padding (the view has margins of its own).
        public var fullBleed: Bool
        public var props: [String: JSONValue]
        enum CodingKeys: String, CodingKey { case component, height, fullBleed, props }
        public init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            component = try c.decode(String.self, forKey: .component); height = c.lenient(.height); props = c.lenient(.props, [:])
            fullBleed = c.lenient(.fullBleed, false)
        }
    }
}

// MARK: - Lenient decoding

extension KeyedDecodingContainer {
    /// The value, or `fallback` when it is missing, null, or not what this SDK expects.
    func lenient<T: Decodable>(_ key: Key, _ fallback: @autoclosure () -> T) -> T {
        ((try? decodeIfPresent(T.self, forKey: key)) ?? nil) ?? fallback()
    }
    func lenient<T: Decodable>(_ key: Key) -> T? {
        (try? decodeIfPresent(T.self, forKey: key)) ?? nil
    }
    /// The elements that decode; the rest are dropped one by one, never the whole array.
    func lenientArray<T: Decodable>(_ key: Key) -> [T] {
        ((try? decodeIfPresent([Lossy<T>].self, forKey: key)) ?? nil)?.compactMap(\.value) ?? []
    }
    /// Blocks: an unknown type is expected (a newer dashboard) and dropped quietly; a known type
    /// that doesn't decode is a bug worth a line in the log.
    func lenientBlocks(_ key: Key) -> [PaywallBlock] {
        let items = ((try? decodeIfPresent([Lossy<PaywallBlock>].self, forKey: key)) ?? nil) ?? []
        return items.compactMap { item in
            if let error = item.error, !(error is PaywallBlock.UnknownType) { HorseLog.warn("paywall block skipped: \(error)") }
            return item.value
        }
    }
}

/// Decodes as nil instead of failing, so one bad element doesn't take its array down.
struct Lossy<T: Decodable>: Decodable {
    let value: T?
    let error: Error?
    init(from decoder: Decoder) throws {
        // Through a single-value container, so JSONDecoder's own handling of URL (a plain string)
        // applies; `T(from:)` would expect URL's keyed form.
        do { value = try decoder.singleValueContainer().decode(T.self); error = nil } catch { value = nil; self.error = error }
    }
}
