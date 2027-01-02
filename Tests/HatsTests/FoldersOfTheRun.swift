import Foundation

final class FoldersOfTheRun {
    static let shared: FoldersOfTheRun = {
        atexit { FoldersOfTheRun.shared.removeAll() }

        return FoldersOfTheRun()
    }()

    private let lock = NSLock()
    private var urls: [URL] = []

    func removeAtTheEnd(_ url: URL) {
        lock.lock()
        defer { lock.unlock() }
        urls.append(url)
    }

    func removeAll() {
        lock.lock()
        defer { lock.unlock() }
        urls.forEach { try? FileManager.default.removeItem(at: $0) }
        urls = []
    }
}
