import Darwin
import Foundation

final class RunningCopy {
    enum Answer {
        case only(RunningCopy)
        case another
        case unknown(String)
    }

    static let fileName = "running.lock"
    static let longestWait: TimeInterval = 5

    private let descriptor: Int32

    private init(holding descriptor: Int32) { self.descriptor = descriptor }

    deinit { close(descriptor) }

    static func claim(_ folder: URL, waiting: TimeInterval = longestWait) -> Answer {
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let path = folder.appendingPathComponent(fileName).path
        let descriptor = open(path, O_RDWR | O_CREAT | O_CLOEXEC | O_NOFOLLOW, 0o600)
        guard descriptor >= 0 else { return .unknown(String(cString: strerror(errno))) }

        let deadline = ProcessInfo.processInfo.systemUptime + waiting
        while flock(descriptor, LOCK_EX | LOCK_NB) != 0 {
            let code = errno
            if code == EINTR { continue }
            guard code == EWOULDBLOCK else {
                close(descriptor)
                return .unknown(String(cString: strerror(code)))
            }
            guard ProcessInfo.processInfo.systemUptime < deadline else {
                close(descriptor)
                return .another
            }
            usleep(100_000)
        }

        return .only(RunningCopy(holding: descriptor))
    }
}
