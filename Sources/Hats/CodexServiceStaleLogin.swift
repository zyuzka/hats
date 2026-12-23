import Foundation

final class CodexServiceStaleLogin {
    static let shared = CodexServiceStaleLogin()

    private let lock = NSLock()
    private var held: String?
    private var isSettled = false

    var recheck: (() -> Void)?
    var onChange: (() -> Void)?

    var account: String? {
        lock.lock()
        defer { lock.unlock() }

        return held
    }

    var needsACheck: Bool {
        lock.lock()
        defer { lock.unlock() }

        return held != nil || !isSettled
    }

    func recheckIfNeeded() {
        guard needsACheck else { return }
        recheck?()
    }

    func setUnknown() {
        lock.lock()
        isSettled = false
        lock.unlock()
    }

    func setAccount(_ account: String?) {
        lock.lock()
        let hasChanged = held != account
        held = account
        isSettled = true
        lock.unlock()
        if hasChanged { onChange?() }
    }
}
