import Foundation

/// A value behind a lock, for state the main actor replaces while any thread may read it.
///
/// `nonisolated(unsafe)` on a reference-counted value (a struct holding dictionaries or sets, or
/// a String) isn't enough: a read that overlaps a write can retain the old storage after the
/// write released it, and the runtime aborts with "deallocated with non-zero retain count".
/// iOS 15 has neither `OSAllocatedUnfairLock` nor `Mutex`, so this is an `NSLock`.
final class Locked<Value>: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: Value

    init(_ value: Value) { stored = value }

    var value: Value {
        get {
            lock.lock()
            defer { lock.unlock() }
            return stored
        }
        set {
            lock.lock()
            let old = stored
            stored = newValue
            lock.unlock()
            _ = old // released after unlocking, so a deinit never runs under the lock
        }
    }
}
