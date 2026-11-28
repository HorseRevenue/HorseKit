import Foundation

/// Product analytics: sessions, screens, the paywall funnel and the app's own events, sent in
/// batches to `POST /v1/customers/{id}/events` (server design §7.10).
///
/// The rules live in `EventRules` (pure, unit-tested) because the parts that matter are the ones
/// that only show up in bad conditions: a queue that must survive being offline for a week, a
/// retry that must not count twice, and a cap that must drop the oldest rather than grow for ever.
///
/// Shape mirrors `Paywalls.swift`: pure rules, then an `@MainActor` reporter that owns the queue.

// MARK: - Event

/// One event waiting to be sent.
struct HorseEvent: Codable, Equatable, Sendable {
    let id: String
    let name: String
    let at: Date
    var sessionId: String?
    var sessionSeq: Int?
    var firstToday: Bool
    var screen: String?
    var previousScreen: String?
    var offeringId: String?
    var placement: String?
    var durationMs: Int?
    var entitled: Bool?
    var props: [String: PropValue]
    /// Who it happened to: a batch is cut when this changes, so events never land on the wrong customer.
    let appUserID: String
    // There is deliberately no `environment` here. Apple only tells us Production / Sandbox / Xcode
    // asynchronously (and sometimes not until a receipt appears), so the whole batch is stamped at
    // send time instead of guessing per event and counting a sandbox run as production.

    var atMilliseconds: Int64 { Int64((at.timeIntervalSince1970 * 1000).rounded()) }
}

/// A property value the server will accept: string, number or boolean. Codable, because the queue
/// is a file and `Any` is not.
enum PropValue: Codable, Equatable, Sendable {
    case string(String)
    case double(Double)
    case int(Int)
    case bool(Bool)

    var json: Any {
        switch self {
        case .string(let s): return s
        case .double(let d): return d
        case .int(let i): return i
        case .bool(let b): return b
        }
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if let b = try? c.decode(Bool.self) { self = .bool(b) } else if let i = try? c.decode(Int.self) {
            self = .int(i)
        } else if let d = try? c.decode(Double.self) {
            self = .double(d)
        } else {
            self = .string(try c.decode(String.self))
        }
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        switch self {
        case .string(let s): try c.encode(s)
        case .double(let d): try c.encode(d)
        case .int(let i): try c.encode(i)
        case .bool(let b): try c.encode(b)
        }
    }
}

// MARK: - Rules (pure, tested)

enum EventRules {
    /// The SDK's own events. `$` is reserved: `track` refuses it, so app code cannot move one of
    /// these counters. Mirrors `SDK_EVENTS` in the server's `core/events.ts`.
    enum Name {
        static let firstOpen = "$first_open"
        static let appOpen = "$app_open"
        static let appUpdate = "$app_update"
        static let sessionStart = "$session_start"
        static let sessionEnd = "$session_end"
        static let screenView = "$screen_view"
        static let paywallShown = "$paywall_shown"
        static let paywallPlanSelected = "$paywall_plan_selected"
        static let paywallClosed = "$paywall_closed"
        static let purchaseStarted = "$purchase_started"
        static let purchaseSucceeded = "$purchase_succeeded"
        static let purchaseCancelled = "$purchase_cancelled"
        static let purchaseFailed = "$purchase_failed"
        static let restore = "$restore"
        static let entitlementGained = "$entitlement_gained"
        static let entitlementLost = "$entitlement_lost"
        static let offeringsFetched = "$offerings_fetched"
        static let configFetched = "$config_fetched"
        static let codeRedeemed = "$code_redeemed"
        static let attributionReceived = "$attribution_received"
        static let eventsDropped = "$events_dropped"
    }

    static let maxNameLength = 48
    static let maxPropertyKeyLength = 40
    static let maxPropertyValueLength = 200
    static let maxProperties = 20
    static let maxScreenLength = 64
    static let batchSize = 50
    /// Events wait this long for company before a request goes out.
    static let batchDelay: TimeInterval = 10
    /// A session ends after this long in the background (or on a cold start).
    static let sessionTimeout: TimeInterval = 30 * 60
    /// The queue holds this much; past it the **oldest** go, and `$events_dropped` says how many.
    static let maxQueuedEvents = 1_000
    static let maxQueueBytes = 1_000_000
    /// A UIKit screen that hosts a SwiftUI view appears as two controllers in the same breath
    /// (`HomeViewController` then `HomeContentView`). A second screen within this window whose
    /// name extends the first is the same screen, not a navigation.
    static let screenCollapseWindow: TimeInterval = 1
    /// Days the "first today" marks are kept (today included).
    static let daysKept = 3
    /// Retry schedule after a failed send, in seconds; the last one repeats.
    static let backoff: [TimeInterval] = [1, 5, 30, 120, 900]

    private static let nameCharacters = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyz0123456789_")
    private static let keyCharacters = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyz0123456789_.")
    private static let screenCharacters = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789 ._/-")

    /// A custom event name, or nil when the app passed something the server would refuse:
    /// `snake_case`, ≤ 48, and never a reserved `$` name.
    static func cleanCustomName(_ raw: String?) -> String? {
        guard let s = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !s.isEmpty, s.count <= maxNameLength else { return nil }
        guard let first = s.unicodeScalars.first, CharacterSet.lowercaseLetters.contains(first) else { return nil }
        guard s.unicodeScalars.allSatisfy(nameCharacters.contains) else { return nil }
        return s
    }

    static func cleanScreen(_ raw: String?) -> String? {
        guard let s = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !s.isEmpty, s.count <= maxScreenLength else { return nil }
        return s.unicodeScalars.allSatisfy(screenCharacters.contains) ? s : nil
    }

    /// The properties the server will keep: at most 20, lower-case keys, strings cut to 200
    /// characters, finite numbers, booleans. Anything else is left out — one bad value must not
    /// cost the event.
    static func cleanProperties(_ raw: [String: Any]?) -> [String: PropValue] {
        guard let raw else { return [:] }
        var out: [String: PropValue] = [:]
        for key in raw.keys.sorted() {
            if out.count >= maxProperties { break }
            let k = key.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !k.isEmpty, k.count <= maxPropertyKeyLength,
                  let first = k.unicodeScalars.first, CharacterSet.lowercaseLetters.contains(first),
                  k.unicodeScalars.allSatisfy(keyCharacters.contains)
            else { continue }
            guard let value = cleanValue(raw[key]) else { continue }
            out[k] = value
        }
        return out
    }

    static func cleanValue(_ value: Any?) -> PropValue? {
        if let s = value as? String {
            let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
            return t.isEmpty ? nil : .string(String(t.prefix(maxPropertyValueLength)))
        }
        // Every Swift number and Bool in a `[String: Any]` bridges to NSNumber, and
        // `NSNumber(1) as? Bool` succeeds — so asking "is it a Bool?" first would turn the
        // number 1 into `true`. CoreFoundation is the only thing that can tell them apart:
        // CFBoolean for a real Bool, then float vs integer for the rest.
        if let n = value as? NSNumber {
            if CFGetTypeID(n) == CFBooleanGetTypeID() { return .bool(n.boolValue) }
            if CFNumberIsFloatType(n as CFNumber) { return n.doubleValue.isFinite ? .double(n.doubleValue) : nil }
            return .int(n.intValue)
        }
        // Linux (and anything not bridged): the plain Swift types.
        if let b = value as? Bool { return .bool(b) }
        if let i = value as? Int { return .int(i) }
        if let d = value as? Double { return d.isFinite ? .double(d) : nil }
        if let f = value as? Float { return f.isFinite ? .double(Double(f)) : nil }
        return nil
    }

    /// A short, sortable, unique id for an event or a batch: milliseconds in base 36, then
    /// randomness. The server takes `[A-Za-z0-9_-]{8,64}`, and sortable ids make a queue readable
    /// when something has gone wrong.
    static func newID(now: Date = Date(), random: () -> UInt64 = { UInt64.random(in: 0...UInt64.max) }) -> String {
        let ms = String(UInt64(max(0, now.timeIntervalSince1970 * 1000)), radix: 36)
        let tail = String(random() % 0x10000000000, radix: 36)
        return ms + "_" + String(repeating: "0", count: max(0, 8 - tail.count)) + tail
    }

    static var localCalendar: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = .current
        return c
    }

    static func dayKey(_ date: Date, calendar: Calendar) -> String {
        let c = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }

    /// Whether this is the first `key` of the local day on this install, and the marks to keep.
    /// The server turns `firstToday` into its only honest unique count (`installs`), the same way
    /// paywall `viewers` already works.
    static func markFirstToday(_ key: String, at date: Date, calendar: Calendar, marks: [String: String]) -> (first: Bool, marks: [String: String]) {
        let today = dayKey(date, calendar: calendar)
        let oldest = dayKey(calendar.date(byAdding: .day, value: -(daysKept - 1), to: date) ?? date, calendar: calendar)
        var kept = marks.filter { $0.value >= oldest && $0.value <= today }
        let first = kept[key] != today
        kept[key] = today
        // One mark per event name and per screen could grow without bound on an app that sends
        // many names; the marks are only worth keeping for the names seen recently.
        if kept.count > 200 { kept = Dictionary(uniqueKeysWithValues: kept.sorted { $0.value > $1.value }.prefix(200).map { ($0.key, $0.value) }) }
        return (first, kept)
    }

    /// Whether the session that was last active at `lastActivity` is still the current one.
    static func sessionIsAlive(lastActivity: Date?, now: Date, timeout: TimeInterval = sessionTimeout) -> Bool {
        guard let lastActivity else { return false }
        let gap = now.timeIntervalSince(lastActivity)
        return gap >= 0 && gap < timeout
    }

    /// Requests to make: consecutive events of one customer, at most `batchSize` each.
    static func batches(_ events: [HorseEvent]) -> [[HorseEvent]] {
        var out: [[HorseEvent]] = []
        for e in events {
            if let last = out.last, last[0].appUserID == e.appUserID, last.count < batchSize {
                out[out.count - 1].append(e)
            } else {
                out.append([e])
            }
        }
        return out
    }

    /// Keeps the queue inside its caps by dropping the **oldest**: the newest events are the ones
    /// a funnel is being read for, and a queue that drops the newest looks like an app that
    /// stopped being used.
    static func trim(_ events: [HorseEvent], maxEvents: Int = maxQueuedEvents) -> (kept: [HorseEvent], dropped: Int) {
        guard events.count > maxEvents else { return (events, 0) }
        return (Array(events.suffix(maxEvents)), events.count - maxEvents)
    }

    static func retryDelay(attempt: Int) -> TimeInterval {
        let base = backoff[min(max(attempt, 1), backoff.count) - 1]
        // Jitter, so every install that lost the network at the same moment does not come back at
        // the same moment.
        return base + Double.random(in: 0...(base / 4))
    }

    /// The request body for one batch. `sentAt` is the device's clock as it sends, which is what
    /// lets the server correct a whole offline backlog by one skew instead of clamping each event.
    static func body(_ events: [HorseEvent], batchId: String, sentAt: Date, installID: String, entitlements: [String], environment: String, device: DeviceFields) -> [String: Any] {
        var out: [String: Any] = [
            "batchId": batchId,
            "sentAt": Int64((sentAt.timeIntervalSince1970 * 1000).rounded()),
            "installId": installID,
            "entitlements": entitlements,
            "events": events.map { e -> [String: Any] in
                var o: [String: Any] = ["id": e.id, "name": e.name, "at": e.atMilliseconds, "environment": environment, "firstToday": e.firstToday]
                if let v = e.sessionId { o["sessionId"] = v }
                if let v = e.sessionSeq { o["sessionSeq"] = v }
                if let v = e.screen { o["screen"] = v }
                if let v = e.previousScreen { o["previousScreen"] = v }
                if let v = e.offeringId { o["offeringId"] = v }
                if let v = e.placement { o["placement"] = v }
                if let v = e.durationMs { o["durationMs"] = v }
                if let v = e.entitled { o["entitled"] = v }
                if !e.props.isEmpty { o["props"] = e.props.mapValues { $0.json } }
                return o
            },
        ]
        let fields = device.json
        if !fields.isEmpty { out["device"] = fields }
        return out
    }

    /// Device facts the request headers don't already carry (the server reads version, build,
    /// platform, SDK version and country from those).
    struct DeviceFields: Equatable, Sendable {
        var osVersion: String?
        var deviceModel: String?
        var locale: String?

        var json: [String: Any] {
            var o: [String: Any] = [:]
            if let osVersion { o["osVersion"] = osVersion }
            if let deviceModel { o["deviceModel"] = deviceModel }
            if let locale { o["locale"] = locale }
            return o
        }
    }
}
