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

    static func findSaved(in url: URL) -> SignInProcess? {
        guard let data = try? PrivateFile(url: url).read() else { return nil }

        return try? JSONDecoder().decode(SignInProcess.self, from: data)
    }

    static func forget(in url: URL) { unlink(url.path) }

    var isRunning: Bool { Self.find(pid) == self }

    var longestEnd: Date { Date(timeIntervalSince1970: TimeInterval(seconds) + Self.longestWait) }

    func isOverdue(at now: Date) -> Bool {
        now >= longestEnd
    }

    func save(to url: URL) {
        do {
            try PrivateFile(url: url).replace(with: JSONEncoder().encode(self), onlyOver: nil)
        } catch {
            Journal.log("signIn.processNotSaved", ["reason": error.localizedDescription])
        }
    }

    func stop() {
        guard isRunning else { return }
        kill(pid, SIGTERM)
    }

    func hasEnded(within limit: TimeInterval) -> Bool {
        let end = DispatchTime.now() + limit
        while isRunning {
            guard DispatchTime.now() < end else { return false }
            usleep(50_000)
        }

        return true
    }
}
