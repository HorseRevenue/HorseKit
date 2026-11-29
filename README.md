# HorseKit

The iOS, iPadOS, macOS, tvOS, watchOS and visionOS SDK for [Horse Revenue](https://horserevenue.app),
the subscriptions backend for App Store apps: purchases through StoreKit 2, entitlements, offerings,
paywalls designed in the dashboard and drawn natively, remote config, experiments, access codes,
attribution and product analytics.

Create your workspace and get your app's public SDK key at [horserevenue.app](https://horserevenue.app).
The Android SDK is [HorseRevenue/horsekit-android](https://github.com/HorseRevenue/horsekit-android).

## Install

In Xcode: **File → Add Package Dependencies…** → `https://github.com/HorseRevenue/horsekit-ios`
→ *Up to Next Major Version* from the current release.

Or in a `Package.swift`:

```swift
dependencies: [
    .package(url: "https://github.com/HorseRevenue/horsekit-ios.git", from: "2.0.0"),
],
targets: [
    .target(name: "YourApp", dependencies: [
        .product(name: "HorseKit", package: "horsekit-ios"),               // always
        .product(name: "HorseKitUI", package: "horsekit-ios"),             // paywalls designed in the dashboard
        // .product(name: "HorseKitSearchAds", package: "horsekit-ios"),   // Apple Search Ads, no tracking prompt
        // .product(name: "HorseKitAttribution", package: "horsekit-ios"), // apps that run ads
    ]),
]
```

Four products, so an app only links what it uses:

| Product | Contains | Links |
| --- | --- | --- |
| `HorseKit` | purchases, entitlements, offerings, remote config, experiments, access codes, analytics | StoreKit only |
| `HorseKitUI` | the paywalls designed in the dashboard, drawn natively (`PaywallView`) | SwiftUI, AVFoundation |
| `HorseKitSearchAds` | Apple Search Ads attribution | AdServices (no tracking prompt) |
| `HorseKitAttribution` | for apps that run ads: IDFA, ATT status, ad-network ids, plus `HorseKitSearchAds` | AdSupport, AppTrackingTransparency, AdServices |

Most apps take `HorseKit` and `HorseKitUI`. Add `HorseKitAttribution` only if the app runs ads:
App Store review asks about App Tracking Transparency the moment the binary links it.

## Use

```swift
import HorseKit

// At launch:
Horse.configure(apiKey: "pk_…",                     // the app's public key, safe in the binary
                appUserID: currentUserID,           // nil → anonymous
                baseURL: URL(string: "https://tally-api-755619271848.us-central1.run.app")!)

// Paywall:
let offerings = try await Horse.shared.offerings()
let result = try await Horse.shared.purchase(package: offerings.current!.weekly!)

// Access:
if Horse.shared.customerInfo?.entitlements.active["pro"] != nil { … }

// Remote config:
let headline = Horse.shared.remoteConfig.string("paywall_headline")
```

The app's public key and its notification URL are on the app's **Settings** tab in the dashboard.

On visionOS a purchase needs a scene to show its sheet in, and the SDK has no view to take one from:
it uses the scene of the app's key window.

### Paywall conversion

Tell Horse when a paywall appears and when it goes away. The dashboard then divides each paywall's
purchases by the times it was seen.

```swift
PaywallView(offering: offering)
    .onAppear    { Horse.shared.paywallShown(offering: offering, placement: "onboarding") }
    .onDisappear { Horse.shared.paywallClosed(offering: offering, placement: "onboarding") }
```

- **`paywallShown(offering:placement:)`** where the paywall appears (`onAppear`, `viewDidAppear`);
  **`paywallClosed(offering:placement:)`** wherever it goes away (dismissed, swiped down, or after
  a purchase). Both take the `Offering` or its identifier; `placement` is optional and says where
  in the app it opened ("onboarding", "settings", …).
- `purchase(package:)` credits the purchase to the package's offering on its own, with the
  placement you gave it in `paywallShown`. `purchase(product:)` is credited to the paywall last
  reported with `paywallShown` if that was in the last 30 minutes. Restores never count.
- Neither call throws or waits: events go out together a moment later, and a failure is only
  logged. Offering and placement ids are letters, digits, `_`, `.` and `-`, up to 64 characters.

### Paywalls designed in the dashboard (`HorseKitUI`)

An offering's paywall can be designed in the dashboard (Offerings → the offering → Paywall): a
background (colour, gradient, image or looping video), blocks — text, media, features, plans, a
free-trial switch, the button, legal links, reviews, a carousel, a comparison table, a countdown
banner, spacers, and views of your own — the theme, the close button, and every word in every
language. The app draws it natively in SwiftUI. Publishing a change reaches installed apps on
their next launch, without a release.

```swift
import HorseKit
import HorseKitUI

.fullScreenCover(isPresented: $showPaywall) {
    PaywallView(placement: "onboarding") {          // the offering the placement names
        LegacyPaywall()                              // optional: shown when there's no design
    }
    .onPurchaseCompleted { info in unlock() }
    .onRestoreCompleted { info in … }
    .onPurchaseFailed { error in … }                 // the user cancelling is not a failure
    .onPaywallDismiss { … }                          // closed, or done after a purchase
}

// Or let HorseKit present it:
ContentView().presentPaywall(isPresented: $showPaywall, placement: "settings")
ContentView().presentPaywallIfNeeded(requiredEntitlement: "pro", placement: "onboarding")
```

`PaywallView()` shows the current offering's paywall, `PaywallView(offering:)` /
`PaywallView(offeringIdentifier:)` a given one (an empty id means the placement's offering, so an
app's own "which offering" setting can go straight in). Inside a sheet or cover it dismisses itself.

**What was bought.** `.onPurchaseCompleted { (purchase: PaywallPurchase) in … }` also says which
package, from which placement, and whether it started a free trial or an intro price
(`purchase.startedFreeTrial`, `.startedIntroOffer`, `.startedWinBackOffer`) — what an ad network's
purchase event wants.
Name the type in the closure to pick it; both handlers may be set. `.onPlanSelected { packageId in
… }` hears each plan the person picks (a sound, an animation).

**Your colours.** `.paywallColors(["background": …, "accent": …])` replaces the design's theme
colours by name — for an app whose look follows a setting (a theme the person chose). Names you
leave out keep the design's colours; a design colour that names another ("selected" → "accent")
follows yours. When those colours change with light and dark, add `.paywallFollowsDeviceAppearance()`
so the paywall is drawn in the device's appearance rather than the design's.

**What it does on its own.** Loads the design in the device's language (served from a disk cache
when the version hasn't changed, so it opens at once; the last copy when offline) and downloads its
images and videos ahead — the current offering's after `offerings()`. Fills in `{{price}}`,
`{{price_per_week}}`, `{{period}}`, `{{trial_length}}`, `{{trial_days}}`, `{{savings}}`, `{{original_price_per_week}}` … from StoreKit in the user's
currency. Asks StoreKit whether the user can still take the intro offer *before* any trial wording
("Start free trial" only to someone who can have one). Buys with `purchase(package:)`, restores,
opens Terms / Privacy, the App Store's redeem and manage sheets, reports shown, plan selected and
closed (conversion per paywall needs no app code), counts closes for a design's "next paywall after
N closes", keeps a banner's countdown running across launches, and puts a grown-up check in front of
buying and links when the design asks for one (kids apps). Reduce Motion stops the button's pulse,
the strips that scroll by and the confetti.

**Your own views.** A *custom* block (or a custom background) names a component; the app draws it,
with the props the dashboard set on it. Unregistered, its space stays empty.

```swift
PaywallView(placement: "onboarding")
    .paywallComponent("mascot") { props in
        LottieView(name: props["animation"]?.stringValue ?? "wave")
    }
```

Set it anywhere above the paywall (once at the root for every paywall in the app). A custom font
named in the theme must be bundled by the app.

**No design?** `PaywallView` shows the `fallback` you gave it (your existing paywall), or a short
"can't be shown" with Retry and Close. `Horse.shared.paywall(for: offering)` throws
`PaywallError.notFound` in that case, if you'd rather decide before presenting anything;
`offering.hasPaywall` says whether the dashboard published one.

**Previews and debug builds.** `PaywallView(design:packages:)` draws a design with made-up products
and buys nothing — for SwiftUI previews and design reviews:

```swift
let design = try JSONDecoder().decode(PaywallDesign.self, from: json)   // the dashboard's export
PaywallView(design: design, packages: [
    PaywallPackage(id: "$rc_annual", product: .init(id: "pro.year", price: 39.99, period: .init(.year), displayName: "Yearly")),
    PaywallPackage(id: "$rc_weekly", product: .init(id: "pro.week", price: 6.99, period: .init(.week),
                                                    intro: .init(kind: .freeTrial, period: .init(.day, 3)), displayName: "Weekly")),
])
```

`PaywallView(placement:draft: true)` shows the unpublished draft (never cached) — for a debug menu,
to check a design on a device before publishing it.

**Win-back offers (1.8, iOS 18+).** Apple's win-back offers bring back someone who cancelled: a
lower price or some time free, for the people App Store Connect's rules admit (paid at least N
months, left between M and K months ago). One App Store Connect doesn't promote reaches nobody
unless the app sells it. A design sells them when its Behaviour says so (`behavior.winBackOffers`):
`PaywallView` then asks StoreKit which offer this Apple ID can redeem on each plan, words that plan
with its `winBack` texts (`{{winback_price}}`, `{{winback_length}}`, `{{winback_period}}`,
`{{winback_price_per_week}}`; the button's and the line under it's `winBack` variant; blocks with
`showIf: winBack`) and buys it with the offer. Everyone else — not eligible, iOS 17, a design that
doesn't sell them — sees and pays the plain price, exactly as before. Without `PaywallView`:

```swift
let offers = await Horse.shared.eligibleWinBackOffers(for: products)    // [productId: PaywallWinBackOffer]
if let offer = await Horse.shared.eligibleWinBackOffer(for: weekly) {   // a Package
    let result = try await Horse.shared.purchase(package: weekly, winBackOffer: offer)
}
```

To preview it, give a made-up product one: `.init(id: "pro.week", price: 9.99, period: .init(.week),
winBack: .init(id: "pro.week.back", kind: .payUpFront, period: .init(.year), price: 19.99))`.

**Old apps, new designs.** A block type or option this version doesn't know is skipped (the rest of
the paywall still shows); a design needing a newer SDK than the app has is refused with
`PaywallError.unsupportedSchema`, which shows the fallback.

### Product analytics (sessions, screens, funnels)

On by default. The SDK records what happens around the money and sends it in batches; the app's own
events go through `track`.

```swift
Horse.shared.track("export_started", ["format": "pdf", "pages": 4])        // your events
PaywallView().horseScreen("Paywall")                                      // SwiftUI screens
Horse.shared.paywallPlanSelected(package: yearly)                         // the funnel step before buying
```

**What it sends on its own, with no app code:** the install's first run and every update, each app
open, sessions with their length (a session survives half an hour in the background), the paywall
funnel — shown, plan selected, purchase started, purchased, cancelled, failed, closed with how long
it was on screen — restores, entitlements gained and lost, offerings and config fetched, codes
redeemed. Every event carries the app version, build, SDK version, platform, OS version, device
model, locale, country, the screen it happened on and whether the install was entitled at the time,
so any of those is a split in the dashboard rather than a project.

**Screens.** SwiftUI needs the one line above: a whole SwiftUI app is one `UIHostingController`, so
there is nothing for an SDK to read. UIKit can be automatic — `screenTracking: .automatic` swizzles
`viewDidAppear` and names the screen after the view controller's class (`PaywallViewController` →
`Paywall`), skipping containers and system chrome. A UIKit controller hosting a SwiftUI view
reports both within the same breath (`HomeViewController`, then `HomeContentView`); the second is
folded into the first, so it counts as one screen named `Home`.

**Names.** `snake_case`, up to 48 characters, no leading `$` (those are the SDK's). Properties take
strings, numbers and booleans — at most 20, strings cut to 200 characters. Keep to a fixed
vocabulary: an id in a name (`user_8f3a1c`) is the one mistake that ruins an events table, and the
server stops accepting new names past 200 per app.

**Offline.** The queue is a file, capped at 1 000 events: it survives being offline for a week,
being backgrounded and being killed, and goes out when the app next has a network. A batch the
server refuses is dropped rather than retried for ever, and anything the SDK had to drop is
reported as `$events_dropped` so a gap in the data says so. On tvOS the file is in Caches, because
an Apple TV gives an app no Application Support; tvOS may empty Caches when space is short.

```swift
Horse.configure(with: .init(apiKey: "pk_…", baseURL: url, analytics: .off))   // nothing is recorded
Horse.configure(with: .init(apiKey: "pk_…", baseURL: url, screenTracking: .automatic))  // UIKit screens
```

Needs a Horse server with the events route; an older one answers 404 and the SDK drops the batch
with a line in the log.

### Attribution (`HorseKitAttribution`, Search Ads alone in `HorseKitSearchAds`)

```swift
// Every launch — sends once per install, needs no tracking prompt:
await Horse.shared.collectAppleSearchAdsAttribution()

// After the App Tracking Transparency prompt, and at launch:
await Horse.shared.collectDeviceIdentifiers()          // $idfv, $attConsentStatus, $idfa if allowed
await Horse.shared.setAppsflyerID(AppsFlyerLib.shared().getAppsFlyerUID())
```

`collectAppleSearchAdsAttribution()` sends the install's AdServices token; the server asks Apple
which Search Ads campaign, ad group and keyword the install came from (or that it didn't), keeps it
on the customer and reports installs, purchases and revenue by campaign on the dashboard's
Search Ads tab. The simulator has no token; TestFlight and Xcode builds get Apple's sample answer,
which the dashboard counts apart.

## Versioning

[Semantic versioning](https://semver.org), tags like `1.4.0`:

- **patch** (`1.4.1`) — a fix, no API change;
- **minor** (`1.5.0`) — new API, old code keeps compiling;
- **major** (`2.0.0`) — something had to break; the changelog says what and how to migrate.

Apps pin `from: "1.0.0"`, so a minor reaches them on the next *File → Packages → Update*, and a
major never arrives by surprise.

Releasing: `./release.sh 1.5.0 "what changed"` — it runs the tests, writes the changelog entry,
commits and pushes the tag. Every push and tag runs `swift build` and `swift test` on CI, and builds
the package for iOS, Mac Catalyst, tvOS, watchOS and visionOS — `swift build` alone compiles none of
the UIKit code.

## Development

```bash
swift build
swift test
xcodebuild -scheme HorseKit-Package -destination 'generic/platform=tvOS' build   # iOS, watchOS, visionOS alike
```

## Support

Questions, bugs and feature requests: open an issue here, or write to
[info@horserevenue.app](mailto:info@horserevenue.app).

## License

MIT — see [LICENSE](LICENSE).
