// Apple Search Ads attribution on its own, for apps that attribute installs but do not track.
//
// This target links AdServices and nothing else: no AdSupport, no AppTrackingTransparency. An app
// on `HorseKitCore` adds this product to attribute Search Ads installs while its binary still
// carries neither the IDFA nor the tracking prompt — which is what a kids app, or any app whose
// privacy manifest declares no tracking, needs. `HorseKit` includes it, so apps that run ads and
// already link the full product see no change.
import Foundation
@_spi(Attribution) import HorseKitCore
#if canImport(AdServices)
import AdServices
#endif

extension Horse {
    /// Apple Search Ads attribution, like Qonversion's `collectAppleSearchAdsAttribution()` and
    /// RevenueCat's `enableAdServicesAttributionTokenCollection()`: sends this install's AdServices
    /// token, which the server trades with Apple for the campaign, ad group and keyword the install
    /// came from (or "not from Search Ads"). The dashboard's Search Ads tab and the customer page
    /// show it; the customer also gets `$mediaSource`, `$campaign`, `$adGroup`, `$keyword`, `$ad`.
    ///
    /// Call it at every launch: it sends once per install and returns at once after that. It needs
    /// no App Tracking Transparency prompt (Apple adds the click date when tracking is allowed).
    /// The simulator has no token; TestFlight and Xcode builds get Apple's sample answer, which the
    /// server keeps apart from real installs.
    public func collectAppleSearchAdsAttribution() async {
        #if canImport(AdServices) && (os(iOS) || os(macOS) || os(visionOS))
        await sendAppleSearchAdsToken { try AAAttribution.attributionToken() }
        #endif
    }
}
