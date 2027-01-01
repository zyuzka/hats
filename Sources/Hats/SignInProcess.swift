import Darwin
import Foundation

struct SignInProcess: Codable, Equatable {
    static let name = "sign-in-process.json"
    static let longestWait: TimeInterval = 15 * 60

    static var url: URL { StateDirectory.url.appendingPathComponent(name) }

    let pid: Int32
    let seconds: UInt64
    let microseconds: UInt64

    static func find(_ pid: Int32) -> SignInProcess? {
        var info = proc_bsdinfo()
        let size = Int32(MemoryLayout<proc_bsdinfo>.size)
        let read = proc_pidinfo(
            pid,
            PROC_PIDTBSDINFO,
            0,
            &info,
            size
        )
        guard read == size, info.pbi_status != UInt32(SZOMB) else { return nil }

        return SignInProcess(pid: pid, seconds: info.pbi_start_tvsec, microseconds: info.pbi_start_tvusec)
    }

    static func findSaved(in url: URL = url) -> SignInProcess? {
        guard let data = try? PrivateFile(url: url).read() else { return nil }

        return try? JSONDecoder().decode(SignInProcess.self, from: data)
    }

    static func forget(in url: URL = url) { unlink(url.path) }

    var isRunning: Bool { Self.find(pid) == self }

    func isStillAwaited(at now: Date = Date()) -> Bool {
        abs(now.timeIntervalSince1970 - TimeInterval(seconds)) < Self.longestWait && isRunning
    }

    func save(to url: URL = url) {
        do {
            try PrivateFile(url: url).replace(with: JSONEncoder().encode(self), onlyOver: nil)
        } catch {
            Journal.log("signIn.processNotSaved", ["reason": error.localizedDescription])
        }
    }

    func hasBeenStopped() -> Bool { isRunning && kill(pid, SIGTERM) == 0 }
}
