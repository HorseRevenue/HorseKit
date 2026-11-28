import Foundation
#if canImport(UIKit) && !os(watchOS)
import UIKit
#endif
#if canImport(SwiftUI)
import SwiftUI
#endif

/// Screen tracking, which is automatic for UIKit and cannot be for SwiftUI.
///
/// UIKit: `viewDidAppear` is swizzled once and every view controller that appears reports its
/// class name. SwiftUI: a whole app is one `UIHostingController`, so there is nothing to swizzle
/// and no navigation state the SDK can read — `.horseScreen("Paywall")` is the one line needed.
/// Pretending otherwise would fill the dashboard with `UIHostingController` forty times.
enum ScreenReporter {
    /// Class names that are containers or system chrome, not screens anyone means.
    static let ignoredClassNames: Set<String> = [
        "UINavigationController", "UITabBarController", "UISplitViewController", "UIPageViewController",
        "UIInputWindowController", "UIPredictionViewController", "UICompatibilityInputViewController",
        "UISystemInputAssistantViewController", "UIEditingOverlayViewController", "UIAlertController",
        "UIActivityViewController", "UIApplicationRotationFollowingController", "UIKeyboardHiddenViewController",
        "_UIAlertControllerTextFieldViewController", "UITransitionView", "UIDropShadowView",
    ]

    /// SwiftUI wrappers that say nothing about which screen this is.
    static let genericWrappers: Set<String> = ["AnyView", "ModifiedContent", "TupleView", "EmptyView", "_ConditionalContent", "NavigationStack", "Group"]

    /// Prefixes that mean "framework internals": a screen named after one is noise.
    static let ignoredPrefixes = ["_UI", "UIHostingController", "UIViewController", "SwiftUI.", "UIKit.", "PU", "SF", "AV", "SKStoreReview"]

    /// A screen name from a view-controller class name, or nil when it is not a screen worth
    /// counting: `PaywallViewController` → `Paywall`, `HomeVC` → `Home`,
    /// `_TtGC7SwiftUI19UIHostingControllerV6MyApp10SplashView_` → `Splash`.
    static func screenName(forClassName raw: String) -> String? {
        // A hosting controller's class name is Swift's mangling of
        // `UIHostingController<MyApp.SplashView>`, which is unreadable and unignorable as text.
        // The view's own name is the last mangled component, and it is the only name here worth
        // having — without this every SwiftUI screen is one `_TtGC7SwiftUI19UIHosting…` string.
        if raw.hasPrefix("_Tt") {
            // A mangled name only reaches here when Swift could not describe the type; read its
            // final component rather than reporting the mangling.
            guard raw.contains("UIHostingController"), let inner = Self.lastMangledComponent(raw) else { return nil }
            guard !genericWrappers.contains(inner) else { return nil }
            return screenName(forClassName: inner)
        }
        // `UIHostingController<MyApp.SplashView>` — the screen is the generic argument, and the
        // innermost one when SwiftUI has wrapped it (`ModifiedContent<HomeView, …>`).
        if let inner = Self.innermostGenericArgument(raw) {
            guard !genericWrappers.contains(inner) else { return nil }
            return screenName(forClassName: inner)
        }
        // Swift classes arrive as "MyApp.PaywallViewController"; the module tells us nothing.
        let bare = raw.split(separator: ".").last.map(String.init) ?? raw
        guard !ignoredClassNames.contains(bare), !ignoredPrefixes.contains(where: { bare.hasPrefix($0) }) else { return nil }
        var name = bare
        // "View" last and only on its own: SwiftUI screens are `SplashView`, UIKit ones are
        // `SplashViewController`, and both should read as `Splash`.
        for suffix in ["ViewController", "ViewModel", "Controller", "Model", "VC", "View"] where name.hasSuffix(suffix) && name.count > suffix.count {
            name = String(name.dropLast(suffix.count))
            break
        }
        // What's left of Xcode's default `ViewController` is "View", which names nothing. A
        // screen called "View" in the dashboard is worse than no screen at all.
        guard name.count >= 3, name != "View", name != "Base" else { return nil }
        return EventRules.cleanScreen(name)
    }

    /// The name inside the outermost `<…>`, preferring a type that looks like a screen: the
    /// generic argument of `UIHostingController<MyApp.HomeContentView>`. A wrapper's own
    /// arguments (`ModifiedContent<HomeView, Padding>`) are read left to right, and a view model
    /// among them is never the screen.
    static func innermostGenericArgument(_ typeName: String) -> String? {
        guard let open = typeName.firstIndex(of: "<"), typeName.hasSuffix(">") else { return nil }
        let inside = String(typeName[typeName.index(after: open)..<typeName.index(before: typeName.endIndex)])
        // Only the first argument matters: SwiftUI wrappers put the content first and their
        // modifiers after it.
        let first = Self.firstGenericArgument(inside)
        // Unwrap before dropping the module: "ModifiedContent<MyApp.LibraryView, Padding>" split
        // on "." gives "LibraryView, Padding>", which is not a name.
        if first.contains("<") { return innermostGenericArgument(first) }
        let bare = first.split(separator: ".").last.map(String.init) ?? first
        return bare.isEmpty ? nil : bare
    }

    /// The first top-level argument of a comma-separated generic list, ignoring commas nested in
    /// further `<…>`.
    static func firstGenericArgument(_ list: String) -> String {
        var depth = 0
        for (i, ch) in list.enumerated() {
            if ch == "<" { depth += 1 }
            if ch == ">" { depth -= 1 }
            if ch == ",", depth == 0 { return String(list.prefix(i)).trimmingCharacters(in: .whitespaces) }
        }
        return list.trimmingCharacters(in: .whitespaces)
    }

    /// The final `<length><identifier>` of a mangled name: `…V14MusicMastering10SplashView_`
    /// → `SplashView`. Returns nil for anything that doesn't parse, which is the right answer —
    /// a screen named after a mangling is worse than no screen.
    ///
    /// Read from the end, not scanned from the start. Scanning forwards lands on a digit inside
    /// a name and takes a slice of it: the first run of this produced "Hom" and "Librar" in a
    /// real dashboard. Anchoring on the end means the length and the name have to agree.
    static func lastMangledComponent(_ mangled: String) -> String? {
        var body = mangled
        while body.hasSuffix("_") { body.removeLast() }
        let chars = Array(body)
        // Longest first: a name is the longest suffix whose length prefix is right before it.
        for length in stride(from: chars.count, through: 1, by: -1) {
            let start = chars.count - length
            let word = String(chars[start...])
            guard word.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "_" }), !word.first!.isNumber else { continue }
            let digits = String(length)
            guard start >= digits.count, String(chars[(start - digits.count)..<start]) == digits else { continue }
            // The digits must start a component, not be the tail of a longer number.
            if start - digits.count > 0, chars[start - digits.count - 1].isNumber { continue }
            return word
        }
        return nil
    }

    #if canImport(UIKit) && !os(watchOS)
    nonisolated(unsafe) private static var report: ((String) -> Void)?
    nonisolated(unsafe) private static var swizzled = false

    /// Swizzles `UIViewController.viewDidAppear` once per process. Exchanging implementations
    /// (rather than replacing one) keeps whatever anything else has already installed working —
    /// several SDKs swizzle this method and they have to coexist.
    static func enableAutomatic(_ report: @escaping (String) -> Void) {
        Self.report = report
        guard !swizzled else { return }
        swizzled = true
        let cls = UIViewController.self
        guard let original = class_getInstanceMethod(cls, #selector(UIViewController.viewDidAppear(_:))),
              let replacement = class_getInstanceMethod(cls, #selector(UIViewController.horse_viewDidAppear(_:)))
        else {
            HorseLog.warn("automatic screen tracking could not be installed; report screens with Horse.shared.screen(…)")
            return
        }
        method_exchangeImplementations(original, replacement)
    }

    /// Containers are not screens: a navigation controller's `viewDidAppear` fires on every push,
    /// so an app whose container is called `BaseNavigationController` would report it between
    /// every pair of real screens. Checked by type rather than by name, because the name is the
    /// app's to choose and this is not.
    static func isContainer(_ controller: UIViewController) -> Bool {
        #if !os(tvOS)
        // The share sheet. tvOS has none, and naming the type there is a compile error.
        if controller is UIActivityViewController { return true }
        #endif
        return controller is UINavigationController || controller is UITabBarController || controller is UISplitViewController
            || controller is UIPageViewController || controller is UIAlertController
    }

    static func viewControllerDidAppear(_ controller: UIViewController) {
        guard let report, !isContainer(controller) else { return }
        // `String(describing:)` gives "UIHostingController<MyApp.HomeContentView>", which is the
        // readable form of what `NSStringFromClass` returns mangled. Parsing the mangling was
        // guesswork that produced "Hom" and "HomeViewModel" in a real dashboard.
        guard let name = screenName(forClassName: String(describing: type(of: controller))) else { return }
        report(name)
    }
    #endif
}

#if canImport(UIKit) && !os(watchOS)
extension UIViewController {
    /// After the exchange this selector holds the original implementation, so calling it here is
    /// calling `viewDidAppear` — not recursion, however much it reads like it.
    @objc fileprivate dynamic func horse_viewDidAppear(_ animated: Bool) {
        horse_viewDidAppear(animated)
        ScreenReporter.viewControllerDidAppear(self)
    }
}
#endif

#if canImport(SwiftUI)
@available(iOS 15.0, macOS 12.0, tvOS 15.0, watchOS 8.0, *)
extension View {
    /// Report this view as a screen while it is on screen: one line per screen, which is as
    /// automatic as SwiftUI gets.
    ///
    /// ```swift
    /// PaywallView().horseScreen("Paywall")
    /// ```
    ///
    /// Reporting the same screen twice in a row does nothing, so putting it on a view that
    /// reappears is safe.
    public func horseScreen(_ name: String) -> some View {
        onAppear { if Horse.isConfigured { Horse.shared.screen(name) } }
    }
}
#endif
