import Foundation

@propertyWrapper
final class Guarded<Value>: @unchecked Sendable {
    private let lock = NSRecursiveLock()
    private var stored: Value

    init(wrappedValue: Value) { stored = wrappedValue }

    var wrappedValue: Value {
        get {
            lock.lock()
            defer { lock.unlock() }
            return stored
        }
        _modify {
            lock.lock()
            defer { lock.unlock() }
            yield &stored
        }
    }
}
