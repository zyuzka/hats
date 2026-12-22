import Darwin
import Foundation

extension CodexConfigFile {
    func findData(at path: URL) throws -> Data? {
        let links = mayFollowALink ? 0 : O_NOFOLLOW
        let fd = Darwin.open(path.path, O_RDONLY | O_NONBLOCK | O_CLOEXEC | links)
        guard fd >= 0 else {
            let code = errno
            if code == ENOENT { return nil }
            if code == ELOOP { throw createFailure("\(name) is a link Hats does not follow") }
            throw createReadFailure(code)
        }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        var info = stat()
        guard fstat(fd, &info) == 0 else { throw createReadFailure(errno) }
        guard info.st_mode & S_IFMT == S_IFREG else { throw createFailure("\(name) is not a regular file") }

        return try handle.readToEnd() ?? Data()
    }

    private func createReadFailure(_ code: Int32) -> Error {
        POSIXError(POSIXErrorCode(rawValue: code) ?? .EIO)
    }
}
