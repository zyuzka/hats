import Darwin
import Foundation

extension CodexConfigFile {
    func findData(at path: URL) throws -> Data? {
        guard FileManager.default.fileExists(atPath: path.path) else { return nil }

        return try Data(contentsOf: path)
    }

    func findDataWithoutLinks(at path: URL) throws -> Data? {
        let fd = Darwin.open(path.path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK)
        guard fd >= 0 else {
            switch errno {
            case ENOENT: return nil
            case ELOOP: throw createFailure("\(name) is a link Hats does not follow")
            default: throw createFailure(String(cString: strerror(errno)))
            }
        }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        var info = stat()
        guard fstat(fd, &info) == 0, info.st_mode & S_IFMT == S_IFREG else {
            throw createFailure("\(name) is not a regular file")
        }

        return try handle.readToEnd() ?? Data()
    }
}
