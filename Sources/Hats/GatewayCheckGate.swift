import Foundation

final class GatewayCheckGate {
    static let shared = GatewayCheckGate()

    private let lock = NSLock()
    private var isOpenNow = true

    var isOpen: Bool {
        lock.lock()
        defer { lock.unlock() }

        return isOpenNow
    }

    func setOpen(_ isOpen: Bool) {
        lock.lock()
        defer { lock.unlock() }
        isOpenNow = isOpen
    }
}
