// HorseKitAttribution is for apps that run ads: the device identifiers (IDFA when tracking is
// authorised, IDFV, the ATT status) and the ad-network ids (Meta, AppsFlyer, Adjust, Firebase…),
// plus Apple Search Ads from HorseKitSearchAds. It links AdSupport and AppTrackingTransparency;
// an app that does not track leaves it out and stays on HorseKit (and HorseKitSearchAds, which
// needs AdServices alone and no tracking prompt).
@_exported import HorseKit
@_exported import HorseKitSearchAds
