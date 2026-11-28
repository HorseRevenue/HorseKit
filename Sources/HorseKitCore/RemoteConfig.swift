import Foundation

/// Values from the Horse Revenue dashboard (Remote config tab), already evaluated for this user:
/// rules by app version / country / subscription state applied, and experiment variants
/// assigned. Read like Firebase Remote Config; refreshed by the SDK, cached offline.
public struct RemoteConfig: Codable, Sendable, Equatable {
    /// key → value (String / Double / Bool / JSON as [String: Any] or [Any]).
    public let values: [String: JSONValue]
    /// experimentId → variantId for experiments this user is currently in.
    public let experiments: [String: String]
    public let fetchedAt: Date

    public static let empty = RemoteConfig(values: [:], experiments: [:], fetchedAt: .distantPast)

    public init(values: [String: JSONValue], experiments: [String: String], fetchedAt: Date) {
        self.values = values; self.experiments = experiments; self.fetchedAt = fetchedAt
    }

    public func string(_ key: String, default d: String = "") -> String {
        switch values[key] {
        case .string(let s)?: return s
        case .number(let n)?: return n == n.rounded() ? String(Int(n)) : String(n)
        case .bool(let b)?: return b ? "true" : "false"
        default: return d
        }
    }
    public func bool(_ key: String, default d: Bool = false) -> Bool {
        switch values[key] {
        case .bool(let b)?: return b
        case .string(let s)?: return ["true", "1", "yes"].contains(s.lowercased())
        case .number(let n)?: return n != 0
        default: return d
        }
    }
    public func number(_ key: String, default d: Double = 0) -> Double {
        switch values[key] {
        case .number(let n)?: return n
        case .string(let s)?: return Double(s) ?? d
        case .bool(let b)?: return b ? 1 : 0
        default: return d
        }
    }
    public func int(_ key: String, default d: Int = 0) -> Int { Int(number(key, default: Double(d))) }
    /// JSON values (objects/arrays) as Foundation types.
    public func json(_ key: String) -> Any? { values[key]?.anyValue }
    public func decode<T: Decodable>(_ key: String, as type: T.Type) -> T? {
        guard let v = values[key], let data = try? JSONEncoder().encode(v) else { return nil }
        return try? JSONDecoder().decode(T.self, from: data)
    }
    public func has(_ key: String) -> Bool { values[key] != nil }
    /// Variant id if this user is in the experiment (nil = not in it / not running).
    public func variant(_ experimentId: String) -> String? { experiments[experimentId] }
    public func isIn(_ experimentId: String, variant: String) -> Bool { experiments[experimentId] == variant }
}

struct RemoteConfigResponse: Decodable {
    let params: [String: JSONValue]
    let experiments: [String: String]
    let ttlSeconds: Int?
}
