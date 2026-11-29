import Foundation

/// What the SDK records on its own, and what `track` records for the app: sessions, screens, the
/// paywall funnel, purchases, and custom events (server design §7.10).
///
/// `Horse` owns identity and entitlements; this type owns the session, the screen and the queue,
/// and asks for the rest through `context` when an event is made. That split is what keeps the
/// session state machine testable without StoreKit, a network or a customer.
@MainActor
final class AnalyticsRecorder {
    /// What `Horse` knows at the moment an event happens.
    struct Context: Equatable, Sendable {
        var appUserID: String
        var entitlements: [String]
        var entitled: Bool
    }

    private let storage: HorseStorage
    private let reporter: EventReporter
    private let context: @MainActor () -> Context
    private let device: EventRules.DeviceFields
    private let now: () -> Date
    private let resolveEnvironment: @Sendable () async -> (name: String, isFinal: Bool)
    private var environment: String?

    private var sessionID: String?
    private var sessionSeq = 0
    private var sessionStartedAt: Date?
    private var currentScreen: String?
    private var previousScreen: String?
    private var currentScreenAt: Date?
    private var started = false
    private var launchNoted = false
    /// Guards the lazy session opening in `makeEvent` against re-entering through `$session_start`.
    private var openingSession = false
    /// Whether the app has actually been in the background. A scene-based app posts
    /// `willEnterForeground` during launch as well, so without this every start reported two
    /// `$app_open`s — "came back" has to mean it left first.
    private var hasBeenBackgrounded = false

    init(
        storage: HorseStorage,
        reporter: EventReporter,
        device: EventRules.DeviceFields,
        context: @escaping @MainActor () -> Context,
        now: @escaping () -> Date = Date.init,
        resolveEnvironment: @escaping @Sendable () async -> (name: String, isFinal: Bool) = { await PaywallTracking.appEnvironment() }
    ) {
        self.storage = storage
        self.reporter = reporter
        self.device = device
        self.context = context
        self.now = now
        self.resolveEnvironment = resolveEnvironment
        reporter.bodyBuilder = { [weak self] batch, batchId in
            guard let self else { return [:] }
            let ctx = self.context()
            return EventRules.body(
                batch,
                batchId: batchId,
                sentAt: self.now(),
                installID: self.storage.installID,
                entitlements: ctx.entitlements,
                environment: self.environment ?? "Production",
                device: self.device
            )
        }
    }

    // MARK: Lifecycle

    /// At launch: pick up what the last run left in the queue, work out whether this install is
    /// new or updated, and open a session.
    func start() async {
        guard !started else { return }
        started = true
        // The environment must be known before anything is sent, or a sandbox run counts as
        // production. It is resolved once and reused; `isFinal` says Apple is sure.
        noteLaunch()
        let resolved = await resolveEnvironment()
        if resolved.isFinal || environment == nil { environment = resolved.name }
        await reporter.loadPersisted()

        resumeOrStartSession(reason: .launch)
        record(EventRules.Name.appOpen)
        reportDroppedIfAny()
    }

    func appWillEnterForeground() {
        guard hasBeenBackgrounded else { return }
        hasBeenBackgrounded = false
        resumeOrStartSession(reason: .foreground)
        record(EventRules.Name.appOpen)
        reportDroppedIfAny()
    }

    /// Whether this install is new or updated, recorded the moment Horse is configured rather than
    /// after `start()` has asked StoreKit which environment it runs in, which can take seconds.
    /// An app that opens its onboarding as soon as remote config answers sent its own first event
    /// before `$first_open` on about half of one app's new installs (Nov 2026), and a funnel
    /// starting at `$first_open` then lost every one of them. Once per launch.
    func noteLaunch() {
        guard !launchNoted else { return }
        launchNoted = true
        let version = DeviceInfo.appVersion
        let lastRun = storage.lastRunVersion
        if lastRun == nil {
            record(EventRules.Name.firstOpen)
        } else if lastRun != version, !version.isEmpty {
            record(EventRules.Name.appUpdate, props: ["from": lastRun ?? "", "to": version])
        }
        storage.lastRunVersion = version
    }

    /// Backgrounding closes nothing on its own — a session survives a glance at another app for
    /// up to 30 minutes — but it is the last safe moment to send what is waiting.
    func appDidEnterBackground() async {
        hasBeenBackgrounded = true
        touch()
        await reporter.flush(context: .background)
    }

    /// The customer is about to change (`logIn` / `logOut`): send what belongs to the old one
    /// first, since events carry whoever was current when they happened.
    func customerWillChange() async {
        await reporter.flush(context: .customerChange)
    }

    func flush() async {
        await reporter.flush(context: .manual)
    }

    // MARK: Sessions

    private enum SessionReason { case launch, foreground }

    private func resumeOrStartSession(reason: SessionReason) {
        guard !openingSession else { return }
        openingSession = true
        defer { openingSession = false }
        let at = now()
        if EventRules.sessionIsAlive(lastActivity: storage.sessionLastActivityAt, now: at), let existing = storage.sessionID {
            sessionID = existing
            sessionSeq = storage.sessionSeq
            sessionStartedAt = storage.sessionStartedAt
            touch()
            return
        }
        // A session that was never closed (the app was killed) ends where it was last seen: the
        // server closes it at its last event, so no duration is invented here.
        endSessionIfOpen(at: storage.sessionLastActivityAt)
        let id = EventRules.newID(now: at)
        sessionID = id
        sessionSeq = 0
        sessionStartedAt = at
        storage.sessionID = id
        storage.sessionSeq = 0
        storage.sessionStartedAt = at
        touch()
        record(EventRules.Name.sessionStart, props: reason == .launch ? ["reason": "launch"] : ["reason": "foreground"])
    }

    /// Closes the session with its length. Called when a new one starts; a session the app never
    /// closed is reported with the length it had when it was last seen.
    private func endSessionIfOpen(at lastSeen: Date?) {
        guard let openID = storage.sessionID, let startedAt = storage.sessionStartedAt, let lastSeen else {
            storage.sessionID = nil
            return
        }
        let seconds = max(0, lastSeen.timeIntervalSince(startedAt))
        // Read before making the event: `makeEvent` advances the stored counter, so asking for
        // it afterwards gives the new session's first number instead of this one's last.
        let lastSeq = storage.sessionSeq
        var event = makeEvent(EventRules.Name.sessionEnd, at: lastSeen, props: [:])
        event.sessionId = openID
        event.sessionSeq = lastSeq
        event.durationMs = Int(seconds * 1000)
        reporter.enqueue(event)
        storage.sessionID = nil
    }

    private func touch() {
        storage.sessionLastActivityAt = now()
    }

    // MARK: Screens

    /// A screen the app reported (`.horseScreen("Paywall")`, or the UIKit swizzle).
    func screen(_ raw: String) {
        guard let name = EventRules.cleanScreen(raw) else {
            HorseLog.warn("screen \"\(raw)\" is empty, over \(EventRules.maxScreenLength) characters or has characters the server refuses — not counted")
            return
        }
        guard name != currentScreen else { return }
        let at = now()
        // One screen, two controllers: a UIKit controller hosting a SwiftUI view reports both,
        // one immediately after the other. Keep the first — the controller is what the app
        // navigates to, and `HomeContent` is the same screen as `Home` by another name.
        if let current = currentScreen, let shownAt = currentScreenAt,
           at.timeIntervalSince(shownAt) < EventRules.screenCollapseWindow,
           name.hasPrefix(current) || current.hasPrefix(name) {
            HorseLog.debug("screen \"\(name)\" folded into \"\(current)\"")
            return
        }
        previousScreen = currentScreen
        currentScreen = name
        currentScreenAt = at
        var event = makeEvent(EventRules.Name.screenView, at: at, props: [:])
        event.screen = name
        event.previousScreen = previousScreen
        let mark = EventRules.markFirstToday("screen:" + name, at: event.at, calendar: EventRules.localCalendar, marks: storage.eventDayMarks)
        storage.eventDayMarks = mark.marks
        event.firstToday = mark.first
        reporter.enqueue(event)
    }

    // MARK: Events

    /// The app's own event. A reserved `$` name, a bad name or a bad property is refused with a
    /// warning rather than sent and dropped server-side, so the mistake is visible in the console
    /// while the app is being written.
    func track(_ rawName: String, props: [String: Any]? = nil) {
        if rawName.hasPrefix("$") {
            HorseLog.warn("track(\"\(rawName)\"): names starting with $ belong to the SDK — not sent")
            return
        }
        guard let name = EventRules.cleanCustomName(rawName) else {
            HorseLog.warn("track(\"\(rawName)\"): a name must be 1–\(EventRules.maxNameLength) characters of a-z, 0-9 and _ , starting with a letter — not sent")
            return
        }
        record(name, props: props)
    }

    /// An SDK event (`$…`) or a validated custom one.
    ///
    /// `markKey` is what `firstToday` counts one of per day: the event's name normally, but the
    /// name *and* the offering for a paywall, because the server turns a paywall's `firstToday`
    /// into its `viewers` — one per install per paywall per day, not one per install per day.
    func record(_ name: String, props: [String: Any]? = nil, offeringId: String? = nil, placement: String? = nil, durationMs: Int? = nil, markKey: String? = nil) {
        var event = makeEvent(name, at: now(), props: EventRules.cleanProperties(props))
        event.offeringId = offeringId
        event.placement = placement
        event.durationMs = durationMs
        let mark = EventRules.markFirstToday(markKey ?? name, at: event.at, calendar: EventRules.localCalendar, marks: storage.eventDayMarks)
        storage.eventDayMarks = mark.marks
        event.firstToday = mark.first
        reporter.enqueue(event)
        touch()
    }

    private func makeEvent(_ name: String, at: Date, props: [String: PropValue]) -> HorseEvent {
        // A screen can appear before `start()` has run — the swizzle is installed first, and the
        // splash screen is up while analytics is still loading its queue. Open the session here
        // rather than letting the event go out with no session and a sequence number that the
        // real first event will then reuse.
        if sessionID == nil { resumeOrStartSession(reason: .launch) }
        sessionSeq += 1
        storage.sessionSeq = sessionSeq
        let ctx = context()
        return HorseEvent(
            id: EventRules.newID(now: at),
            name: name,
            at: at,
            sessionId: sessionID,
            sessionSeq: sessionSeq,
            firstToday: false,
            screen: currentScreen,
            previousScreen: nil,
            offeringId: nil,
            placement: nil,
            durationMs: nil,
            entitled: ctx.entitled,
            props: props,
            appUserID: ctx.appUserID
        )
    }

    /// The SDK's own admission that its queue overflowed or that the server refused a batch. A gap
    /// in the data says so out loud rather than reading as a quiet drop in usage.
    private func reportDroppedIfAny() {
        let dropped = reporter.takeDropped()
        guard dropped > 0 else { return }
        record(EventRules.Name.eventsDropped, props: ["count": dropped])
    }
}
