// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "HorseKit",
    platforms: [.iOS(.v15), .macOS(.v12), .tvOS(.v15), .watchOS(.v8), .visionOS(.v1)],
    products: [
        // Everything, attribution included (IDFA, ATT status, ad-network ids): for apps that run ads.
        .library(name: "HorseKit", targets: ["HorseKit"]),
        // Purchases, entitlements and remote config only: the app links neither AdSupport nor
        // AppTrackingTransparency, for apps that do not track.
        .library(name: "HorseKitCore", targets: ["HorseKitCore"]),
        // The paywalls designed in the dashboard, drawn natively in SwiftUI (`PaywallView`).
        // `HorseKit` includes it; an app on `HorseKitCore` adds this product to get them.
        .library(name: "HorseKitUI", targets: ["HorseKitUI"]),
        // Apple Search Ads attribution alone: links AdServices and neither AdSupport nor
        // AppTrackingTransparency. `HorseKit` includes it; an app on `HorseKitCore` adds this
        // product to attribute Search Ads installs without carrying the IDFA or the tracking
        // prompt — what a kids app, or any app declaring no tracking, needs.
        .library(name: "HorseKitSearchAds", targets: ["HorseKitSearchAds"]),
    ],
    targets: [
        .target(name: "HorseKitCore", path: "Sources/HorseKitCore"),
        .target(name: "HorseKitUI", dependencies: ["HorseKitCore"], path: "Sources/HorseKitUI"),
        .target(name: "HorseKitSearchAds", dependencies: ["HorseKitCore"], path: "Sources/HorseKitSearchAds"),
        .target(name: "HorseKit", dependencies: ["HorseKitCore", "HorseKitUI", "HorseKitSearchAds"], path: "Sources/HorseKit"),
        .testTarget(name: "HorseKitTests", dependencies: ["HorseKit", "HorseKitCore", "HorseKitUI", "HorseKitSearchAds"], path: "Tests/HorseKitTests"),
    ]
)
