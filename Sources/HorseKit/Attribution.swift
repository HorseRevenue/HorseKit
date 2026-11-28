import Foundation
@_spi(Attribution) import HorseKitCore
#if canImport(UIKit)
import UIKit
#endif
#if canImport(AdSupport)
import AdSupport
#endif
#if canImport(AppTrackingTransparency)
import AppTrackingTransparency
#endif

/// Attribution attributes — the RevenueCat-named keys the server's ad integrations read (Meta
/// Ads today). Each helper is a thin wrapper over `setAttributes`; `nil` clears the attribute.
///
/// ```swift
/// // After the App Tracking Transparency prompt (and again whenever it may have changed):
/// await Horse.shared.collectDeviceIdentifiers()
/// await Horse.shared.setFBAnonymousID(AppEvents.shared.anonymousID)   // Meta SDK
/// ```
///
/// The IP address and User-Agent are recorded by the server from the SDK's own requests.
extension Horse {
    // MARK: Device identifiers

    /// Sets `$idfv`, `$attConsentStatus` (`notDetermined` / `restricted` / `denied` /
    /// `authorized`) and — only when tracking is authorised and the value is real — `$idfa`.
    /// Never shows the ATT prompt itself; call it after your prompt resolves.
    public func collectDeviceIdentifiers() async {
        var attributes: [String: String?] = [:]
        #if canImport(UIKit) && !os(watchOS)
        if let idfv = UIDevice.current.identifierForVendor?.uuidString { attributes["$idfv"] = idfv }
        #endif
        let status = Self.attConsentStatus
        if let status { attributes["$attConsentStatus"] = status }
        #if canImport(AdSupport)
        if status == "authorized" {
            let idfa = ASIdentifierManager.shared().advertisingIdentifier.uuidString
            if idfa != "00000000-0000-0000-0000-000000000000" { attributes["$idfa"] = idfa }
        }
        #endif
        guard !attributes.isEmpty else { return }
        await setAttributes(attributes)
    }

    /// App Tracking Transparency status in RevenueCat's spelling, nil where ATT doesn't exist.
    nonisolated static var attConsentStatus: String? {
        #if canImport(AppTrackingTransparency)
        switch ATTrackingManager.trackingAuthorizationStatus {
        case .notDetermined: return "notDetermined"
        case .restricted: return "restricted"
        case .denied: return "denied"
        case .authorized: return "authorized"
        @unknown default: return "notDetermined"
        }
        #else
        return nil
        #endif
    }

    // MARK: Third-party ids

    /// Meta: `AppEvents.shared.anonymousID` from the Facebook SDK → `$fbAnonId`.
    public func setFBAnonymousID(_ id: String?) async { await setAttributes(["$fbAnonId": id]) }
    /// AppsFlyer: `AppsFlyerLib.shared().getAppsFlyerUID()` → `$appsflyerId`.
    public func setAppsflyerID(_ id: String?) async { await setAttributes(["$appsflyerId": id]) }
    /// Firebase: `Analytics.appInstanceID()` → `$firebaseAppInstanceId`.
    public func setFirebaseAppInstanceID(_ id: String?) async { await setAttributes(["$firebaseAppInstanceId": id]) }
    /// Mixpanel: `Mixpanel.mainInstance().distinctId` → `$mixpanelDistinctId`.
    public func setMixpanelDistinctID(_ id: String?) async { await setAttributes(["$mixpanelDistinctId": id]) }

    // MARK: Contact (hashed by the server before it reaches an ad network)

    public func setPhoneNumber(_ phoneNumber: String?) async { await setAttributes(["$phoneNumber": phoneNumber]) }

    // MARK: Campaign

    public func setMediaSource(_ mediaSource: String?) async { await setAttributes(["$mediaSource": mediaSource]) }
    public func setCampaign(_ campaign: String?) async { await setAttributes(["$campaign": campaign]) }
    public func setAdGroup(_ adGroup: String?) async { await setAttributes(["$adGroup": adGroup]) }
    public func setAd(_ ad: String?) async { await setAttributes(["$ad": ad]) }
    public func setKeyword(_ keyword: String?) async { await setAttributes(["$keyword": keyword]) }
    public func setCreative(_ creative: String?) async { await setAttributes(["$creative": creative]) }
}
