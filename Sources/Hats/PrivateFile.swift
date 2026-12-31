import Darwin
import Foundation

enum PrivateFileError: LocalizedError {
    case readBackDiffered
    case changedMeanwhile

    var errorDescription: String? {
        switch self {
        case .readBackDiffered: return "the new file does not read back as it was written"
        case .changedMeanwhile: return "the file changed while its new version was written"
        }
    }
}

struct PrivateFile {
    static let permissions: mode_t = 0o600

    let url: URL
    var readBack: (URL) throws -> Data = { try Data(contentsOf: $0) }

    func append(_ data: Data) throws {
        try createTheFolder()
        let handle = try open(url, O_WRONLY | O_APPEND | O_CREAT | O_CLOEXEC)
        defer { try? handle.close() }
        try handle.write(contentsOf: data)
    }

    func replace(with data: Data, onlyOver earlier: Data?) throws {
        try createTheFolder()
        let fresh = url.appendingPathExtension("new")
        unlink(fresh.path)
        do {
            let handle = try open(fresh, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC)
            defer { try? handle.close() }
            try handle.write(contentsOf: data)
            try handle.synchronize()
            guard try readBack(fresh) == data else { throw PrivateFileError.readBackDiffered }
            if let earlier, try Data(contentsOf: url) != earlier { throw PrivateFileError.changedMeanwhile }
            try CodexHome.systemRename(fresh, url)
        } catch {
            unlink(fresh.path)
            throw error
        }
    }

    func closeToOthers() throws {
        guard chmod(url.path, Self.permissions) == 0 else { throw Self.lastError }
    }

    private func createTheFolder() throws {
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
    }

    private func open(_ url: URL, _ flags: Int32) throws -> FileHandle {
        let descriptor = Darwin.open(url.path, flags, Self.permissions)
        guard descriptor >= 0 else { throw Self.lastError }
        let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
        guard fchmod(descriptor, Self.permissions) == 0 else { throw Self.lastError }

        return handle
    }

    private static var lastError: Error { POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
}
