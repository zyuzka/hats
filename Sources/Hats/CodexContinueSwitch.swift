import Foundation

final class CodexContinueSwitch {
    private let lock = NSLock()
    private var save: Int?

    var savePercent: Int? {
        lock.lock()
        defer { lock.unlock() }

        return save
    }

    func set(savePercent: Int?) {
        lock.lock()
        save = savePercent
        lock.unlock()
    }
}
