// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "HorseKit",
    platforms: [.iOS(.v15), .macOS(.v12), .tvOS(.v15), .watchOS(.v8), .visionOS(.v1)],
    products: [
        // Purchases, entitlements, offerings, remote config, experiments, access codes and product
        // analytics. StoreKit only: no AdSupport, no AppTrackingTransparency. Every app adds this.
        .library(name: "HorseKit", targets: ["HorseKit"]),
        // The paywalls designed in the dashboard, drawn natively in SwiftUI (`PaywallView`).
        .library(name: "HorseKitUI", targets: ["HorseKitUI"]),
        // Apple Search Ads attribution: links AdServices and neither AdSupport nor
        // AppTrackingTransparency, so no tracking prompt (kids apps, apps declaring no tracking).
        .library(name: "HorseKitSearchAds", targets: ["HorseKitSearchAds"]),
        // For apps that run ads: IDFA, ATT status and ad-network ids, plus HorseKitSearchAds.
        // Links AdSupport and AppTrackingTransparency.
        .library(name: "HorseKitAttribution", targets: ["HorseKitAttribution"]),
    ],
    targets: [
        .target(name: "HorseKit", path: "Sources/HorseKit"),
        .target(name: "HorseKitUI", dependencies: ["HorseKit"], path: "Sources/HorseKitUI"),
        .target(name: "HorseKitSearchAds", dependencies: ["HorseKit"], path: "Sources/HorseKitSearchAds"),
        .target(name: "HorseKitAttribution", dependencies: ["HorseKit", "HorseKitSearchAds"], path: "Sources/HorseKitAttribution"),
        .testTarget(name: "HorseKitTests", dependencies: ["HorseKit", "HorseKitUI", "HorseKitSearchAds", "HorseKitAttribution"], path: "Tests/HorseKitTests"),
    ]
)
