// HorseKit is HorseKitCore plus the attribution helpers (IDFA, ATT status, ad-network ids),
// HorseKitUI's paywalls and HorseKitSearchAds' Apple Search Ads attribution. Apps that run no ads
// link HorseKitCore instead and carry neither AdSupport nor AppTrackingTransparency — adding
// HorseKitUI for paywalls, and HorseKitSearchAds to attribute Search Ads installs, which needs
// AdServices alone and no tracking prompt.
@_exported import HorseKitCore
@_exported import HorseKitSearchAds
@_exported import HorseKitUI
