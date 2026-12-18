import Darwin
import Foundation

extension CodexConfigFile {
    func writeTemporary(_ text: String, beside path: URL) throws -> URL {
        let folder = path.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var info = stat()
        let mode = stat(path.path, &info) == 0 ? mode_t(info.st_mode & 0o700) : 0o600
        let temporary = folder.appendingPathComponent(".config-hats-\(UUID().uuidString)")
        let fd = Darwin.open(
            temporary.path,
            O_CREAT | O_EXCL | O_WRONLY,
            mode
        )
        guard fd >= 0 else { throw createFailure(String(cString: strerror(errno))) }
        let data = Data(text.utf8)
        var failure: String?
        data.withUnsafeBytes { raw in
            var sent = 0
            while sent < raw.count {
                let count = Darwin.write(
                    fd,
                    raw.baseAddress?.advanced(by: sent),
                    raw.count - sent
                )
                guard count > 0 else {
                    failure = String(cString: strerror(errno))
                    return
                }
                sent += count
            }
        }
        if failure == nil, fchmod(fd, mode) != 0 || fsync(fd) != 0 { failure = String(cString: strerror(errno)) }
        Darwin.close(fd)
        guard let failure else { return temporary }
        unlink(temporary.path)
        throw createFailure(failure)
    }
}
