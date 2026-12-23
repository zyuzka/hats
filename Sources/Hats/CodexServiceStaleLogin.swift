import Foundation

final class CodexServiceStaleLogin {
    static let shared = CodexServiceStaleLogin()

    private let lock = NSLock()
    private var held: String?

    var recheck: (() -> Void)?
    var onChange: (() -> Void)?

    var account: String? {
        lock.lock()
        defer { lock.unlock() }

        return held
    }

    func recheckIfHeld() {
        guard account != nil else { return }
        recheck?()
    }

    func setAccount(_ account: String?) {
        lock.lock()
        let hasChanged = held != account
        held = account
        lock.unlock()
        if hasChanged { onChange?() }
    }
}
