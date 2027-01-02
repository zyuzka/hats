import Darwin
import Foundation

struct PrivateFile {
    static let permissions: mode_t = 0o600
    static let unfinishedSuffix = "new"

    private static let mostLinks = 32
    private static let leftoverAge: TimeInterval = 24 * 3600

    let url: URL
    var readBack: (URL) throws -> Data = { try Data(contentsOf: $0) }

    var size: Int? {
        var facts = stat()

        return stat(url.path, &facts) == 0 ? Int(facts.st_size) : nil
    }

    var isALink: Bool {
        var facts = stat()

        return lstat(url.path, &facts) == 0 && facts.st_mode & S_IFMT == S_IFLNK
    }

    func read() throws -> Data? { try read(findTheRealFile()) }

    func append(_ data: Data) throws {
        try createTheFolder()
        let handle = try open(findTheRealFile(), O_WRONLY | O_APPEND | O_CREAT)
        defer { try? handle.close() }
        try close(handle)
        try handle.write(contentsOf: data)
    }

    func replace(with data: Data, onlyOver earlier: Data?) throws {
        try createTheFolder()
        let real = try findTheRealFile()
        removeLeftovers(beside: real)
        let fresh = real
            .appendingPathExtension(UUID().uuidString)
            .appendingPathExtension(Self.unfinishedSuffix)
        let handle = try open(fresh, O_WRONLY | O_CREAT | O_EXCL)
        defer { try? handle.close() }
        do {
            try close(handle)
            try handle.write(contentsOf: data)
            try handle.synchronize()
            guard try readBack(fresh) == data else { throw PrivateFileError.readBackDiffered }
            if let earlier, try read(real) != earlier { throw PrivateFileError.changedMeanwhile }
            guard rename(fresh.path, real.path) == 0 else {
                throw PrivateFileError.notReplaced(url.lastPathComponent, reason: String(cString: strerror(errno)))
            }
        } catch {
            unlink(fresh.path)
            throw error
        }
    }

    func closeToOthers() throws {
        guard let handle = try openIfPresent(findTheRealFile()) else { return }
        defer { try? handle.close() }
        try close(handle)
    }

    private func close(_ handle: FileHandle) throws {
        guard fchmod(handle.fileDescriptor, Self.permissions) == 0 else { throw Self.lastError }
    }

    private func read(_ real: URL) throws -> Data? {
        guard let handle = try openIfPresent(real) else { return nil }
        defer { try? handle.close() }

        return try handle.readToEnd() ?? Data()
    }

    private func createTheFolder() throws {
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
    }

    private func findTheRealFile() throws -> URL {
        var path = url.path
        for _ in 0..<Self.mostLinks {
            var facts = stat()
            guard lstat(path, &facts) == 0 else {
                guard errno == ENOENT else { throw Self.lastError }
                return URL(fileURLWithPath: path)
            }
            switch facts.st_mode & S_IFMT {
            case S_IFREG:
                return URL(fileURLWithPath: path)
            case S_IFLNK:
                let next = try FileManager.default.destinationOfSymbolicLink(atPath: path)
                let folder = (path as NSString).deletingLastPathComponent
                path = next.hasPrefix("/") ? next : folder + "/" + next
            default:
                throw PrivateFileError.notAPlainFile(url.lastPathComponent)
            }
        }
        throw PrivateFileError.tooManyLinks(url.lastPathComponent)
    }

    private func removeLeftovers(beside real: URL) {
        let folder = real.deletingLastPathComponent()
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        for leftover in names.filter({ isUnfinished($0, of: real) }).map(folder.appendingPathComponent) {
            let facts = try? FileManager.default.attributesOfItem(atPath: leftover.path)
            guard let changed = facts?[.modificationDate] as? Date,
                  facts?[.type] as? FileAttributeType == .typeRegular,
                  Date().timeIntervalSince(changed) > Self.leftoverAge
            else { continue }
            unlink(leftover.path)
        }
    }

    private func isUnfinished(_ name: String, of real: URL) -> Bool {
        let (start, end) = (real.lastPathComponent + ".", "." + Self.unfinishedSuffix)
        guard name.hasPrefix(start), name.hasSuffix(end) else { return false }

        return UUID(uuidString: String(name.dropFirst(start.count).dropLast(end.count))) != nil
    }

    private func openIfPresent(_ real: URL) throws -> FileHandle? {
        do {
            return try open(real, O_RDONLY)
        } catch let error as POSIXError where error.code == .ENOENT {
            return nil
        }
    }

    private func open(_ real: URL, _ flags: Int32) throws -> FileHandle {
        let descriptor = Darwin.open(real.path, flags | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC, Self.permissions)
        guard descriptor >= 0 else { throw Self.lastError }
        let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
        var facts = stat()
        guard fstat(descriptor, &facts) == 0 else { throw Self.lastError }
        guard facts.st_mode & S_IFMT == S_IFREG else {
            throw PrivateFileError.notAPlainFile(url.lastPathComponent)
        }

        return handle
    }

    private static var lastError: Error { POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
}
