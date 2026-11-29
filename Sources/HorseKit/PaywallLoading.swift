import Foundation
import CryptoKit

// MARK: - Fetching a paywall design

extension Horse {
    /// The paywall designed for `offering` in the dashboard, in the device's language.
    ///
    /// Served from the disk cache when it is the version `offerings()` reported and the device
    /// still prefers the same languages, so a paywall opens without waiting for the network. A
    /// stale copy is better than none: offline, the last one fetched is returned. `draft: true`
    /// fetches the unpublished draft for a debug build — never cached.
    ///
    /// Throws `PaywallError.notFound` when the offering has no published design: show the app's
    /// own paywall then.
    public func paywall(for offering: Offering, draft: Bool = false) async throws -> Paywall {
        if !draft, !offering.mayHavePaywall { throw PaywallError.notFound(offeringId: offering.identifier) }
        return try await paywall(offeringIdentifier: offering.identifier, version: offering.paywallVersion, draft: draft)
    }

    /// `paywall(for:)` by offering id. Without the version `offerings()` knows, it always asks.
    public func paywall(forOfferingIdentifier identifier: String, draft: Bool = false) async throws -> Paywall {
        try await paywall(offeringIdentifier: identifier, version: nil, draft: draft)
    }

    private func paywall(offeringIdentifier id: String, version: Int?, draft: Bool) async throws -> Paywall {
        let cache = PaywallCache(apiKey: configuration.apiKey)
        let locales = PaywallCache.preferredLocales
        // Fetched by this SDK, too: the server leaves out what an older one can't draw right (a
        // win-back block), so a copy an older build of the app cached is asked for again.
        if !draft, let version, let cached = cache.load(id), cached.locales == locales, cached.paywall.version == version, cached.sdkVersion == HorseAPI.sdkVersion {
            return cached.paywall
        }
        do {
            guard let data = try await api.paywall(offeringId: id, locales: locales, draft: draft) else {
                cache.remove(id)
                throw PaywallError.notFound(offeringId: id)
            }
            let paywall = try PaywallCache.decode(data)
            if !draft { cache.save(id, data: data, locales: locales) }
            return paywall
        } catch let error as PaywallError {
            throw error
        } catch {
            if !draft, let cached = cache.load(id) {
                HorseLog.warn("paywall \(id): \(error.localizedDescription); showing the cached version \(cached.paywall.version)")
                return cached.paywall
            }
            throw error
        }
    }

    /// The design and every image and video it shows, in the background.
    func prefetchPaywall(for offering: Offering) {
        Task { [weak self] in
            guard let self, let paywall = try? await self.paywall(for: offering) else { return }
            await PaywallAssetCache.shared.prefetch(paywall.design.assetURLs)
        }
    }
}

// MARK: - The disk cache of designs

/// One file per offering in Caches: the `paywall` object as the server sent it, the languages it
/// was asked for and the SDK that asked. Caches, not Application Support: losing it costs one
/// request.
struct PaywallCache {
    let directory: URL

    init(apiKey: String) {
        let base = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first ?? FileManager.default.temporaryDirectory
        directory = base.appendingPathComponent("HorseKit/Paywalls/" + String(apiKey.suffix(8)), isDirectory: true)
    }

    /// What the device asks the server for: `Locale.preferredLanguages`, which also follows the
    /// app's own language setting.
    static var preferredLocales: [String] { Array(Locale.preferredLanguages.prefix(10)) }

    static func decode(_ data: Data) throws -> Paywall {
        let paywall: Paywall
        do { paywall = try JSONDecoder().decode(Paywall.self, from: data) } catch {
            HorseLog.error("paywall decode failed: \(error)")
            throw HorseError.invalidResponse
        }
        guard paywall.design.schemaVersion <= PaywallDesign.supportedSchemaVersion else { throw PaywallError.unsupportedSchema(paywall.design.schemaVersion) }
        return paywall
    }

    private func file(_ offeringId: String) -> URL {
        // Offering ids are letters, digits and _ . $ - : safe as file names, except a leading dot.
        directory.appendingPathComponent("o_" + offeringId + ".json")
    }

    /// `sdkVersion` is nil for a copy saved before 1.8, which didn't record it.
    func load(_ offeringId: String) -> (paywall: Paywall, locales: [String], sdkVersion: String?)? {
        guard let data = try? Data(contentsOf: file(offeringId)),
              let o = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let locales = o["locales"] as? [String], let raw = o["paywall"],
              let body = try? JSONSerialization.data(withJSONObject: raw),
              let paywall = try? Self.decode(body) else { return nil }
        return (paywall, locales, o["sdk"] as? String)
    }

    func save(_ offeringId: String, data: Data, locales: [String], sdkVersion: String = HorseAPI.sdkVersion) {
        guard let raw = try? JSONSerialization.jsonObject(with: data),
              let out = try? JSONSerialization.data(withJSONObject: ["locales": locales, "paywall": raw, "sdk": sdkVersion]) else { return }
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try? out.write(to: file(offeringId), options: .atomic)
    }

    func remove(_ offeringId: String) { try? FileManager.default.removeItem(at: file(offeringId)) }
}

// MARK: - Images and videos

extension PaywallDesign {
    /// Every image and video the design shows, for prefetching.
    public var assetURLs: [URL] {
        var out: [URL] = []
        func add(_ u: URL?) { if let u, !out.contains(u) { out.append(u) } }
        func icon(_ s: String?) { if let s, s.hasPrefix("https://") || s.hasPrefix("http://") { add(URL(string: s)) } }
        switch background {
        case .image(let url, _, _): add(url)
        case .video(let url, let poster, _): add(poster); add(url)
        default: break
        }
        for b in content + footer {
            switch b.kind {
            case .media(let m): add(m.poster); add(m.url)
            case .carousel(let c): c.images.forEach(add)
            case .features(let f): f.items.forEach { icon($0.icon) }
            case .banner(let banner): icon(banner.icon)
            default: break
            }
        }
        return out
    }
}

/// Downloaded paywall images and videos, on disk by URL, so a paywall opens fully drawn and a
/// video plays from a file instead of buffering. File URLs (previews, bundled art) are used as
/// they are.
@_spi(HorseKitUI)
public actor PaywallAssetCache {
    public static let shared = PaywallAssetCache()

    nonisolated let directory: URL
    private var inFlight: [URL: Task<URL?, Never>] = [:]
    private let session: URLSession

    init() {
        let base = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first ?? FileManager.default.temporaryDirectory
        directory = base.appendingPathComponent("HorseKit/PaywallAssets", isDirectory: true)
        let cfg = URLSessionConfiguration.default
        cfg.timeoutIntervalForRequest = 30
        cfg.timeoutIntervalForResource = 120
        session = URLSession(configuration: cfg)
    }

    /// Where `url` is on disk, if it already is (no waiting).
    public nonisolated func cachedFile(for url: URL) -> URL? {
        if url.isFileURL { return url }
        let f = file(for: url)
        return FileManager.default.fileExists(atPath: f.path) ? f : nil
    }

    /// `url` on disk, downloading it first if need be; nil when it can't be had.
    public func file(_ url: URL) async -> URL? {
        if let f = cachedFile(for: url) { return f }
        if let running = inFlight[url] { return await running.value }
        let target = file(for: url)
        let directory = directory
        let session = session
        let task = Task<URL?, Never> {
            do {
                let (tmp, response) = try await session.download(from: url)
                guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else { return nil }
                try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
                try? FileManager.default.removeItem(at: target)
                try FileManager.default.moveItem(at: tmp, to: target)
                return target
            } catch {
                HorseLog.warn("paywall asset \(url.lastPathComponent): \(error.localizedDescription)")
                return nil
            }
        }
        inFlight[url] = task
        let result = await task.value
        inFlight[url] = nil
        return result
    }

    public func prefetch(_ urls: [URL]) async {
        await withTaskGroup(of: Void.self) { group in
            for u in urls where cachedFile(for: u) == nil { group.addTask { _ = await self.file(u) } }
        }
    }

    private nonisolated func file(for url: URL) -> URL {
        let hash = SHA256.hash(data: Data(url.absoluteString.utf8)).map { String(format: "%02x", $0) }.joined()
        let ext = url.pathExtension.isEmpty ? "" : "." + url.pathExtension.lowercased()
        return directory.appendingPathComponent(String(hash.prefix(32)) + ext)
    }
}

// MARK: - What an install remembers about a paywall

/// Closes counted for `nextPaywall` and when a banner's countdown started, per install. UserDefaults
/// under the SDK's `tally.` prefix.
@_spi(HorseKitUI)
public struct PaywallMemory {
    let defaults: UserDefaults
    let prefix: String

    public init(defaults: UserDefaults = .standard, namespace: String) {
        self.defaults = defaults
        self.prefix = "tally.\(namespace).paywall."
    }

    /// The configured SDK's memory, or one of its own for previews.
    @MainActor public static var current: PaywallMemory {
        Horse.isConfigured ? PaywallMemory(defaults: Horse.shared.configuration.userDefaults, namespace: String(Horse.shared.configuration.apiKey.suffix(8))) : PaywallMemory(namespace: "preview")
    }

    public func closes(_ offeringId: String) -> Int { defaults.integer(forKey: prefix + "closes." + offeringId) }

    /// Counts a close of `offeringId`'s paywall; true when this one should open the next paywall
    /// instead of dismissing.
    public func recordClose(_ offeringId: String, next: PaywallDesign.Behavior.NextPaywall?) -> Bool {
        let r = Self.afterClose(count: closes(offeringId), next: next)
        defaults.set(r.count, forKey: prefix + "closes." + offeringId)
        return r.openNext
    }

    /// The Nth close opens the next paywall and starts the count again, so it comes back every N
    /// closes rather than on every close after the Nth.
    public static func afterClose(count: Int, next: PaywallDesign.Behavior.NextPaywall?) -> (count: Int, openNext: Bool) {
        let n = count + 1
        guard let next else { return (n, false) }
        return n >= next.afterCloses ? (0, true) : (n, false)
    }

    /// When this install first saw the banner's countdown (now, if this is the first time).
    public func timerStart(offeringId: String, blockId: String, now: Date = Date()) -> Date {
        let k = prefix + "timer." + offeringId + "." + blockId
        if let d = defaults.object(forKey: k) as? Date { return d }
        defaults.set(now, forKey: k)
        return now
    }
}

/// The SDK's log, for HorseKitUI (`Horse.setLogHandler` sees these lines too).
@_spi(HorseKitUI)
public enum PaywallLog {
    public static func warn(_ message: String) { HorseLog.warn(message) }
}
