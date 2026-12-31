import Darwin
import Foundation

struct ClaudeRefreshLock {
    enum State: Equatable {
        case held
        case free
        case unreadable(String)
    }

    static let folderName = ".oauth_refresh.lock"
    static let abandonedAfter: TimeInterval = 60

    private static let step: TimeInterval = 0.1

    let folder: URL?

    init(of configuration: CLIConfiguration) {
        folder = CLIState.findLoginFolder(environment: configuration.variables, home: configuration.home)?
            .appendingPathComponent(Self.folderName)
    }

    func getState(at now: Date = Date()) -> State {
        guard let folder else { return .unreadable("the login folder has no absolute path") }
        var facts = stat()
        guard stat(folder.path, &facts) == 0 else {
            return errno == ENOENT ? .free : .unreadable(String(cString: strerror(errno)))
        }
        guard facts.st_mode & S_IFMT == S_IFDIR else { return .unreadable("it is not a folder") }
        let touched = TimeInterval(facts.st_mtimespec.tv_sec) + TimeInterval(facts.st_mtimespec.tv_nsec) / 1_000_000_000

        return now.timeIntervalSince1970 - touched > Self.abandonedAfter ? .free : .held
    }

    func waitForTheEnd(within limit: TimeInterval) -> RenewalWait {
        let started = DispatchTime.now().uptimeNanoseconds
        while true {
            let waited = TimeInterval(DispatchTime.now().uptimeNanoseconds - started) / 1_000_000_000
            guard getState() == .held else { return RenewalWait(hasEnded: true, seconds: waited) }
            guard waited < limit else { return RenewalWait(hasEnded: false, seconds: waited) }
            Thread.sleep(forTimeInterval: min(Self.step, limit - waited))
        }
    }
}

struct RenewalWait: Equatable {
    let hasEnded: Bool
    let seconds: TimeInterval
}
