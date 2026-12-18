import Foundation

final class CodexContinueSwitch {
    private let lock = NSLock()
    private var value = false

    var isOn: Bool {
        lock.lock()
        defer { lock.unlock() }

        return value
    }

    func set(_ isOn: Bool) {
        lock.lock()
        value = isOn
        lock.unlock()
    }
}
