import Foundation
import os

public enum HorseLogLevel: Int, Comparable, Sendable {
    case debug = 0, info, warn, error, off
    public static func < (a: HorseLogLevel, b: HorseLogLevel) -> Bool { a.rawValue < b.rawValue }
}

enum HorseLog {
    static let logger = os.Logger(subsystem: "com.horse.sdk", category: "Horse")
    nonisolated(unsafe) static var level: HorseLogLevel = .warn
    nonisolated(unsafe) static var handler: (@Sendable (HorseLogLevel, String) -> Void)?

    static func debug(_ m: @autoclosure () -> String) { log(.debug, m()) }
    static func info(_ m: @autoclosure () -> String) { log(.info, m()) }
    static func warn(_ m: @autoclosure () -> String) { log(.warn, m()) }
    static func error(_ m: @autoclosure () -> String) { log(.error, m()) }

    private static func log(_ l: HorseLogLevel, _ m: String) {
        guard l >= level else { return }
        if let handler { handler(l, m); return }
        switch l {
        case .debug: logger.debug("\(m, privacy: .public)")
        case .info: logger.info("\(m, privacy: .public)")
        case .warn: logger.warning("\(m, privacy: .public)")
        case .error: logger.error("\(m, privacy: .public)")
        case .off: break
        }
    }
}
