import Darwin
import Foundation

enum CodexConfigOutcome: Equatable {
    case unchanged
    case written
    case removed
    case foreign(String)
    case unsupported
}

struct CodexConfigFile {
    static let attempts = 3

    let url: URL
    var rename: (URL, URL) throws -> Void = CodexHome.systemRename
    var beforeRename: (() -> Void)?
    var journalName = "codexGateway.config"
    var mayFollowALink = true

    func apply(_ edit: (String?) -> CodexConfigEdit) throws -> CodexConfigOutcome {
        for attempt in 1...Self.attempts {
            let path = try target()
            let original = try read(path)
            switch edit(original) {
            case .unchanged:
                return .unchanged
            case .foreign(let value):
                return .foreign(value)
            case .unsupported:
                return .unsupported
            case .emptied:
                guard try read(path) == original else { continue }
                try FileManager.default.removeItem(at: path)
                return .removed
            case .changed(let text):
                guard try hasWritten(
                    text,
                    over: original,
                    at: path,
                    attempt: attempt
                ) else { continue }
                return .written
            }
        }
        Journal.log("\(journalName).gaveUp")
        throw createFailure("\(name) kept changing while Hats wrote it")
    }

    var name: String { url.lastPathComponent }

    func hasWritten(
        _ text: String,
        over original: String?,
        at path: URL,
        attempt: Int
    ) throws -> Bool {
        let temporary = try writeTemporary(text, beside: path)
        defer { unlink(temporary.path) }
        beforeRename?()
        guard try read(path) == original else {
            Journal.log("\(journalName).changedMeanwhile", [
                "attempt": String(attempt),
            ])
            return false
        }
        guard mayFollowALink || !isALink(url) else { throw createFailure("\(name) is a link Hats does not follow") }
        do {
            try rename(temporary, path)
        } catch {
            throw createWriteFailure(from: error)
        }
        guard try read(path) == text else {
            Journal.log("\(journalName).readBackDiffered", [
                "attempt": String(attempt),
            ])
            return false
        }

        return true
    }

    func createFailure(_ why: String) -> CodexError {
        .configWriteFailed(path: (url.path as NSString).abbreviatingWithTildeInPath, why: why)
    }

    func createWriteFailure(from error: Error) -> CodexError {
        if case .writeFailed(let why) = error as? CodexError { return createFailure(why) }

        return createFailure(error.localizedDescription)
    }

    func target() throws -> URL {
        guard mayFollowALink || !isALink(url) else { throw createFailure("\(name) is a link Hats does not follow") }
        var current = url
        for _ in 0..<8 {
            guard let destination = try? FileManager.default.destinationOfSymbolicLink(atPath: current.path) else {
                return current
            }
            current = URL(fileURLWithPath: destination, relativeTo: current.deletingLastPathComponent())
                .standardizedFileURL
        }
        throw createFailure("\(name) is a chain of links Hats does not follow")
    }

    func isALink(_ path: URL) -> Bool {
        var info = stat()

        return lstat(path.path, &info) == 0 && info.st_mode & S_IFMT == S_IFLNK
    }

    func read(_ path: URL) throws -> String? {
        guard mayFollowALink || !isALink(path) else { throw createFailure("\(name) is a link Hats does not follow") }
        guard FileManager.default.fileExists(atPath: path.path) else { return nil }
        let data = try Data(contentsOf: path)
        guard let text = String(data: data, encoding: .utf8) else {
            throw createFailure("\(name) is not UTF-8 text")
        }
        return text
    }
}
