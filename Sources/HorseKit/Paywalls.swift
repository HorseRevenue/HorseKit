import Foundation
import StoreKit

// MARK: - Conversion per paywall

extension Horse {
    /// Tell Horse a paywall is on screen — call it where the paywall appears (SwiftUI
    /// `.onAppear`, UIKit `viewDidAppear`), with the offering it shows and, if you like, where in
    /// the app it was opened ("onboarding", "settings", …). The dashboard divides each paywall's
    /// purchases by the times it was seen.
    ///
    /// It also becomes the *presented paywall*: `purchase(package:)` from the same offering
    /// carries its placement, and `purchase(product:)` in the next 30 minutes is credited to it.
    ///
    /// Never throws and never waits for the network: events go out together a moment later.
    /// Ids are letters, digits, `_`, `.` and `-`, at most 64 characters; anything else is
    /// logged and not counted (a bad placement only drops the placement).
    public func paywallShown(offering: String, placement: String? = nil) {
        // With analytics on, the impression is an event (`$paywall_shown`) and the old
        // `paywall-events` request is not sent: the server counts views, viewers and closes from
        // either one, and sending both would count every impression twice.
        paywalls.shown(offering: offering, placement: placement, appUserID: appUserID, sendImpression: analytics == nil)
        guard let analytics, let id = PaywallTracking.cleanID(offering) else { return }
        analytics.record(
            EventRules.Name.paywallShown,
            offeringId: id,
            placement: PaywallTracking.cleanID(placement),
            markKey: EventRules.Name.paywallShown + ":" + id
        )
    }

    /// `paywallShown(offering:placement:)` with the offering the paywall shows.
    public func paywallShown(offering: Offering, placement: String? = nil) {
        paywallShown(offering: offering.identifier, placement: placement)
    }

    /// Tell Horse the paywall went away — closed, swiped down, or after a purchase. Ends the
    /// presented paywall if it is this offering.
    public func paywallClosed(offering: String, placement: String? = nil) {
        let dwell = paywalls.dwellMilliseconds(offering: offering)
        paywalls.closed(offering: offering, placement: placement, appUserID: appUserID, sendImpression: analytics == nil)
        guard let analytics, let id = PaywallTracking.cleanID(offering) else { return }
        analytics.record(EventRules.Name.paywallClosed, offeringId: id, placement: PaywallTracking.cleanID(placement), durationMs: dwell)
    }

    /// Tell Horse which plan the user picked on the paywall, before they buy — the funnel step
    /// between seeing a paywall and starting a purchase, and usually the one that explains a bad
    /// conversion. `productId` is optional and goes in as a property.
    public func paywallPlanSelected(offering: String, productId: String? = nil, placement: String? = nil) {
        guard let analytics, let id = PaywallTracking.cleanID(offering) else { return }
        analytics.record(
            EventRules.Name.paywallPlanSelected,
            props: productId.map { ["product_id": $0] },
            offeringId: id,
            placement: PaywallTracking.cleanID(placement)
        )
    }

    /// `paywallPlanSelected(offering:productId:placement:)` for a package.
    public func paywallPlanSelected(package: Package, placement: String? = nil) {
        paywallPlanSelected(offering: package.offeringIdentifier, productId: package.storeProduct.id, placement: placement)
    }

    /// `paywallClosed(offering:placement:)` with the offering the paywall showed.
    public func paywallClosed(offering: Offering, placement: String? = nil) {
        paywallClosed(offering: offering.identifier, placement: placement)
    }
}

// MARK: - Model

/// One `paywallShown` / `paywallClosed` call, waiting to be sent.
struct PaywallEvent: Equatable, Sendable {
    enum Kind: String, Sendable { case shown, closed }
    let kind: Kind
    let offeringId: String
    let placement: String?
    /// The first "shown" of this offering on this install today (local day). Always false on "closed".
    let firstToday: Bool
    let at: Date
    /// Who saw it: events go to the customer that was current when they happened.
    let appUserID: String

    var atMilliseconds: Int64 { Int64((at.timeIntervalSince1970 * 1000).rounded()) }
}

/// The paywall the app last reported with `paywallShown` and hasn't closed.
struct PresentedPaywall: Equatable, Sendable {
    let offeringId: String
    let placement: String?
    let shownAt: Date
}

/// The paywall a purchase came from, as the transactions request carries it.
struct PaywallContext: Equatable, Sendable {
    let offeringId: String
    let placement: String?

    var json: [String: Any] {
        var o: [String: Any] = ["offeringId": offeringId]
        if let placement { o["placement"] = placement }
        return o
    }
}

// MARK: - Rules (pure, tested)

enum PaywallTracking {
    /// `purchase(product:)` is credited to a paywall shown at most this long ago.
    static let attributionWindow: TimeInterval = 30 * 60
    static let maxIDLength = 64
    static let batchSize = 50
    static let batchDelayNanoseconds: UInt64 = 1_500_000_000
    /// Days the "shown today" map remembers (today included).
    static let daysKept = 3

    private static let idCharacters = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789_.-")

    /// Trimmed id, or nil when it is empty, longer than 64 characters or has a character the
    /// server refuses (anything but A-Z a-z 0-9 _ . -).
    static func cleanID(_ raw: String?) -> String? {
        guard let s = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !s.isEmpty,
              s.count <= maxIDLength, s.unicodeScalars.allSatisfy(idCharacters.contains) else { return nil }
        return s
    }

    /// The device's local day, Gregorian, so day keys sort as text whatever calendar the user has.
    static var localCalendar: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = .current
        return c
    }

    static func dayKey(_ date: Date, calendar: Calendar) -> String {
        let c = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }

    /// Records a "shown" of `offeringId`: whether it is the first one today, and the map to keep
    /// (offering id → last day shown), pruned to the last `daysKept` days.
    static func markShown(_ offeringId: String, at date: Date, calendar: Calendar, seen: [String: String]) -> (firstToday: Bool, seen: [String: String]) {
        let today = dayKey(date, calendar: calendar)
        let oldest = dayKey(calendar.date(byAdding: .day, value: -(daysKept - 1), to: date) ?? date, calendar: calendar)
        var kept = seen.filter { $0.value >= oldest && $0.value <= today }
        let first = kept[offeringId] != today
        kept[offeringId] = today
        return (first, kept)
    }

    /// `purchase(package:)`: the package's own offering; the placement only when the presented
    /// paywall is that offering.
    static func paywallForPackage(offeringId raw: String, presented: PresentedPaywall?) -> PaywallContext? {
        guard let offeringId = cleanID(raw) else { return nil }
        let placement = presented?.offeringId == offeringId ? presented?.placement : nil
        return PaywallContext(offeringId: offeringId, placement: placement)
    }

    /// `purchase(product:)`: the presented paywall, if it was shown in the last 30 minutes.
    static func paywallForProduct(presented: PresentedPaywall?, now: Date) -> PaywallContext? {
        guard let presented, now.timeIntervalSince(presented.shownAt) <= attributionWindow else { return nil }
        return PaywallContext(offeringId: presented.offeringId, placement: presented.placement)
    }

    /// `POST v1/customers/{id}/paywall-events` body. `placement` is left out when there is none.
    static func eventsBody(_ events: [PaywallEvent], environment: String) -> [String: Any] {
        ["events": events.map { e -> [String: Any] in
            var o: [String: Any] = [
                "type": e.kind.rawValue,
                "offeringId": e.offeringId,
                "firstToday": e.firstToday,
                "at": e.atMilliseconds,
                "environment": environment,
            ]
            if let placement = e.placement { o["placement"] = placement }
            return o
        }]
    }

    /// Requests to make: consecutive events of one customer, at most `batchSize` each.
    static func batches(_ events: [PaywallEvent]) -> [(appUserID: String, events: [PaywallEvent])] {
        var out: [(appUserID: String, events: [PaywallEvent])] = []
        for e in events {
            if let last = out.last, last.appUserID == e.appUserID, last.events.count < batchSize {
                out[out.count - 1].events.append(e)
            } else {
                out.append((e.appUserID, [e]))
            }
        }
        return out
    }

    // MARK: Environment

    /// "Production", "Sandbox" or "Xcode". From the app transaction where the OS has it (final:
    /// worth caching); otherwise from the receipt, which can still appear later (not final).
    static func appEnvironment() async -> (name: String, isFinal: Bool) {
        if #available(iOS 16.0, macOS 13.0, tvOS 16.0, watchOS 9.0, *) {
            do {
                let environment: AppStore.Environment
                switch try await AppTransaction.shared {
                case .verified(let t): environment = t.environment
                case .unverified(let t, _): environment = t.environment
                }
                return (environmentName(environment), true)
            } catch {
                HorseLog.debug("no app transaction (\(error.localizedDescription)); telling the environment from the receipt")
            }
        }
        return (environmentFromReceipt(Bundle.main.appStoreReceiptURL) { FileManager.default.fileExists(atPath: $0.path) }, false)
    }

    @available(iOS 16.0, macOS 13.0, tvOS 16.0, watchOS 9.0, *)
    static func environmentName(_ environment: AppStore.Environment) -> String {
        switch environment {
        case .sandbox: return "Sandbox"
        case .xcode: return "Xcode"
        default: return "Production"
        }
    }

    /// Before iOS 16: no receipt → an Xcode build; a sandbox receipt → TestFlight / sandbox.
    static func environmentFromReceipt(_ url: URL?, exists: (URL) -> Bool) -> String {
        guard let url, exists(url) else { return "Xcode" }
        return url.lastPathComponent == "sandboxReceipt" ? "Sandbox" : "Production"
    }
}

// MARK: - Reporter

/// Keeps the presented paywall and sends paywall events in small batches, fire-and-forget:
/// nothing is retried or persisted, and a failure is only logged.
@MainActor
final class PaywallReporter {
    typealias Send = @Sendable (_ appUserID: String, _ events: [PaywallEvent], _ environment: String) async throws -> Void
    typealias ResolveEnvironment = @Sendable () async -> (name: String, isFinal: Bool)

    private(set) var presented: PresentedPaywall?
    private(set) var queue: [PaywallEvent] = []
    private let storage: HorseStorage
    private let send: Send
    private let resolveEnvironment: ResolveEnvironment
    private var environment: String?
    private var scheduled: Task<Void, Never>?

    init(storage: HorseStorage, send: @escaping Send, resolveEnvironment: @escaping ResolveEnvironment = { await PaywallTracking.appEnvironment() }) {
        self.storage = storage
        self.send = send
        self.resolveEnvironment = resolveEnvironment
    }

    /// `sendImpression: false` keeps the presented paywall and the "first today" mark but sends
    /// nothing: the analytics pipeline is reporting this impression as an event instead.
    func shown(offering: String, placement: String?, appUserID: String, at now: Date = Date(), sendImpression: Bool = true) {
        guard let offeringId = validOffering(offering, call: "paywallShown") else { return }
        let placement = validPlacement(placement, call: "paywallShown")
        let mark = PaywallTracking.markShown(offeringId, at: now, calendar: PaywallTracking.localCalendar, seen: storage.paywallShownDays)
        storage.paywallShownDays = mark.seen
        presented = PresentedPaywall(offeringId: offeringId, placement: placement, shownAt: now)
        guard sendImpression else { return }
        enqueue(PaywallEvent(kind: .shown, offeringId: offeringId, placement: placement, firstToday: mark.firstToday, at: now, appUserID: appUserID))
    }

    /// How long the paywall has been on screen, if this is the one that is: the dwell a
    /// `$paywall_closed` carries, which is what makes "they looked for two seconds" visible.
    func dwellMilliseconds(offering: String, at now: Date = Date()) -> Int? {
        guard let presented, presented.offeringId == PaywallTracking.cleanID(offering) else { return nil }
        return Int(max(0, now.timeIntervalSince(presented.shownAt)) * 1000)
    }

    func closed(offering: String, placement: String?, appUserID: String, at now: Date = Date(), sendImpression: Bool = true) {
        guard let offeringId = validOffering(offering, call: "paywallClosed") else { return }
        let placement = validPlacement(placement, call: "paywallClosed")
        if presented?.offeringId == offeringId { presented = nil }
        guard sendImpression else { return }
        enqueue(PaywallEvent(kind: .closed, offeringId: offeringId, placement: placement, firstToday: false, at: now, appUserID: appUserID))
    }

    func context(forPackageFrom offeringId: String) -> PaywallContext? {
        PaywallTracking.paywallForPackage(offeringId: offeringId, presented: presented)
    }

    func contextForProduct(now: Date = Date()) -> PaywallContext? {
        PaywallTracking.paywallForProduct(presented: presented, now: now)
    }

    /// Sends whatever is waiting now (also what the timer does).
    func flush() async {
        scheduled?.cancel()
        scheduled = nil
        let events = queue
        queue = []
        guard !events.isEmpty else { return }
        let environment = await currentEnvironment()
        for batch in PaywallTracking.batches(events) {
            do {
                try await send(batch.appUserID, batch.events, environment)
                HorseLog.debug("sent \(batch.events.count) paywall event(s)")
            } catch HorseError.server(let status, _, _) where status == 404 {
                HorseLog.debug("paywall events not sent: this Horse server doesn't take them yet")
            } catch {
                HorseLog.warn("paywall events not sent: \(error.localizedDescription)")
            }
        }
    }

    private func enqueue(_ event: PaywallEvent) {
        queue.append(event)
        if queue.count >= PaywallTracking.batchSize {
            Task { await self.flush() }
        } else if scheduled == nil {
            scheduled = Task { [weak self] in
                try? await Task.sleep(nanoseconds: PaywallTracking.batchDelayNanoseconds)
                guard !Task.isCancelled, let self else { return }
                // Not cancellable from here on: a cancelled task would cancel the request too.
                self.scheduled = nil
                await self.flush()
            }
        }
    }

    private func currentEnvironment() async -> String {
        if let environment { return environment }
        let resolved = await resolveEnvironment()
        if resolved.isFinal { environment = resolved.name }
        return resolved.name
    }

    private func validOffering(_ raw: String, call: String) -> String? {
        guard let id = PaywallTracking.cleanID(raw) else {
            HorseLog.warn("\(call): offering \"\(raw)\" is empty, over \(PaywallTracking.maxIDLength) characters or not just A-Z a-z 0-9 _ . - — not counted")
            return nil
        }
        return id
    }

    private func validPlacement(_ raw: String?, call: String) -> String? {
        guard let raw, !raw.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        guard let id = PaywallTracking.cleanID(raw) else {
            HorseLog.warn("\(call): placement \"\(raw)\" is over \(PaywallTracking.maxIDLength) characters or not just A-Z a-z 0-9 _ . - — sent without it")
            return nil
        }
        return id
    }
}
