import Foundation

/// The events waiting to be sent, on disk.
///
/// A file, not `UserDefaults`: a plist rewrite per event would be a main-thread write thousands of
/// times a day, and the queue is the one piece of SDK state that must survive a week offline, a
/// cold start and a crash. One JSON array per write, in Application Support (Caches on tvOS),
/// excluded from backups — these are telemetry, not the user's data, and restoring them onto a new
/// device would send someone else's events.
actor EventStore {
    /// Application Support, except on tvOS. An Apple TV does not let an app create Application
    /// Support (the simulator does, so only a device shows it), and a queue pointed there never
    /// reached the disk: it lived in memory and died with the app. Caches is writable and outlasts
    /// a launch; tvOS may empty it when space is short and the app is not running, which loses a
    /// backlog of telemetry and nothing else.
    #if os(tvOS)
    static let searchPath: FileManager.SearchPathDirectory = .cachesDirectory
    #else
    static let searchPath: FileManager.SearchPathDirectory = .applicationSupportDirectory
    #endif

    private let url: URL?
    private let encoder: JSONEncoder = {
        let e = JSONEncoder()
        e.dateEncodingStrategy = .millisecondsSince1970
        return e
    }()
    private let decoder: JSONDecoder = {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .millisecondsSince1970
        return d
    }()

    /// `nil` url (no writable directory, which does happen in extensions and on a full disk)
    /// means the queue lives only in memory: events are then lost on a kill, never crash.
    init(apiKey: String, fileManager: FileManager = .default, directory: URL? = nil) {
        let dir: URL? = directory ?? fileManager.urls(for: Self.searchPath, in: .userDomainMask).first
        guard let dir else {
            self.url = nil
            return
        }
        let folder = dir.appendingPathComponent("Horse", isDirectory: true)
        try? fileManager.createDirectory(at: folder, withIntermediateDirectories: true)
        var excluded = URLResourceValues()
        excluded.isExcludedFromBackup = true
        var folderURL = folder
        try? folderURL.setResourceValues(excluded)
        self.url = folder.appendingPathComponent("events-\(String(apiKey.suffix(8))).json")
    }

    func load() -> [HorseEvent] {
        guard let url, let data = try? Data(contentsOf: url) else { return [] }
        guard let events = try? decoder.decode([HorseEvent].self, from: data) else {
            // A half-written or outdated file is not worth a migration: drop it and keep going.
            try? FileManager.default.removeItem(at: url)
            return []
        }
        return events
    }

    /// Replaces the file with `events` (and removes it when there is nothing left to keep).
    func save(_ events: [HorseEvent]) {
        guard let url else { return }
        guard !events.isEmpty else {
            try? FileManager.default.removeItem(at: url)
            return
        }
        guard var data = try? encoder.encode(events) else { return }
        // The byte cap is enforced here because this is where bytes are known: drop the oldest
        // until it fits, rather than refusing to save and losing everything.
        var kept = events
        while data.count > EventRules.maxQueueBytes, kept.count > 1 {
            kept = Array(kept.suffix(kept.count / 2))
            guard let smaller = try? encoder.encode(kept) else { return }
            data = smaller
        }
        try? data.write(to: url, options: .atomic)
    }

    func clear() {
        guard let url else { return }
        try? FileManager.default.removeItem(at: url)
    }
}

/// Collects events, batches them, sends them, and keeps the ones that did not go out.
///
/// Flushes when: 50 events are waiting, 10 seconds pass, the app goes to the background, a session
/// ends, the customer changes, or the app launches and finds a file. A failure backs off
/// (1 s → 15 min, jittered) and the events stay on disk; a 4xx is never retried, because a batch
/// the server refuses would otherwise be retried for the life of the install.
@MainActor
final class EventReporter {
    typealias Send = @Sendable (_ appUserID: String, _ body: [String: Any]) async throws -> Void
    /// `permanent` = the server refused this batch (4xx): dropping it is the only way out.
    typealias IsPermanentFailure = @Sendable (Error) -> Bool

    private let store: EventStore
    private let send: Send
    private let isPermanent: IsPermanentFailure
    private var queue: [HorseEvent] = []
    private var scheduled: Task<Void, Never>?
    private var sending = false
    private var attempt = 0
    private var persistTask: Task<Void, Never>?
    /// Events the SDK itself had to drop, owned up to in `$events_dropped`.
    private(set) var droppedSinceLastReport = 0
    private var loaded = false

    init(store: EventStore, send: @escaping Send, isPermanent: @escaping IsPermanentFailure) {
        self.store = store
        self.send = send
        self.isPermanent = isPermanent
    }

    /// Reads whatever the last run left behind. Called once, at launch.
    func loadPersisted() async {
        guard !loaded else { return }
        loaded = true
        let saved = await store.load()
        guard !saved.isEmpty else { return }
        queue = saved + queue
        let trimmed = EventRules.trim(queue)
        queue = trimmed.kept
        droppedSinceLastReport += trimmed.dropped
        HorseLog.debug("analytics: \(queue.count) event(s) waiting from a previous run")
        schedule()
    }

    func enqueue(_ event: HorseEvent) {
        queue.append(event)
        let trimmed = EventRules.trim(queue)
        if trimmed.dropped > 0 {
            queue = trimmed.kept
            droppedSinceLastReport += trimmed.dropped
            HorseLog.warn("analytics: queue full, dropped \(trimmed.dropped) of the oldest event(s)")
        }
        persist()
        if queue.count >= EventRules.batchSize {
            Task { await self.flush() }
        } else {
            schedule()
        }
    }

    /// How many events are waiting (tests and the drop counter).
    var pendingCount: Int { queue.count }

    func takeDropped() -> Int {
        let n = droppedSinceLastReport
        droppedSinceLastReport = 0
        return n
    }

    private func schedule() {
        guard scheduled == nil, !queue.isEmpty else { return }
        let delay = attempt > 0 ? EventRules.retryDelay(attempt: attempt) : EventRules.batchDelay
        scheduled = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
            guard !Task.isCancelled, let self else { return }
            self.scheduled = nil
            await self.flush()
        }
    }

    /// Writing the whole queue on every event means 50 file writes during a burst (and made the
    /// test suite take 30 seconds). Coalesce them: a save lands within two seconds, and anything
    /// that matters — a flush, backgrounding — forces one immediately. The cost of the trade is
    /// losing up to two seconds of events if the app is killed in that window.
    private func persist() {
        guard persistTask == nil else { return }
        persistTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            guard let self else { return }
            self.persistTask = nil
            await self.persistNow()
        }
    }

    private func persistNow() async {
        persistTask?.cancel()
        persistTask = nil
        await store.save(queue)
    }

    /// Sends what is waiting. Safe to call at any moment; one send at a time.
    func flush(context: Flush = .timer) async {
        scheduled?.cancel()
        scheduled = nil
        guard !sending, !queue.isEmpty else {
            await persistNow()
            return
        }
        sending = true
        defer { sending = false }

        for batch in EventRules.batches(queue) {
            let batchId = EventRules.newID()
            do {
                try await send(batch[0].appUserID, bodyFor(batch, batchId: batchId))
                queue.removeFirst(min(batch.count, queue.count))
                attempt = 0
                await persistNow()
                HorseLog.debug("analytics: sent \(batch.count) event(s)\(context == .background ? " (backgrounding)" : "")")
            } catch {
                if isPermanent(error) {
                    // The server will refuse it every time; keeping it would retry for ever.
                    HorseLog.warn("analytics: \(batch.count) event(s) refused and dropped: \(error.localizedDescription)")
                    queue.removeFirst(min(batch.count, queue.count))
                    droppedSinceLastReport += batch.count
                    attempt = 0
                    await persistNow()
                    continue
                }
                attempt += 1
                HorseLog.debug("analytics: send failed (attempt \(attempt)): \(error.localizedDescription)")
                await persistNow()
                schedule()
                return
            }
        }
    }

    enum Flush: Equatable, Sendable { case timer, background, sessionEnd, customerChange, manual }

    // Set by Horse before each flush; the reporter does not know about identity or entitlements.
    var bodyBuilder: (@MainActor (_ batch: [HorseEvent], _ batchId: String) -> [String: Any])?

    private func bodyFor(_ batch: [HorseEvent], batchId: String) -> [String: Any] {
        if let bodyBuilder { return bodyBuilder(batch, batchId) }
        return EventRules.body(batch, batchId: batchId, sentAt: Date(), installID: "", entitlements: [], environment: "Production", device: .init())
    }
}
