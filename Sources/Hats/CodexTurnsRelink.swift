import Foundation

final class CodexTurnsRelink: CodexServiceLink {
    private var link: CodexServiceLink
    private let connect: () throws -> CodexServiceLink

    init(_ link: CodexServiceLink, connect: @escaping () throws -> CodexServiceLink) {
        self.link = link
        self.connect = connect
    }

    func read(_ thread: String) throws -> CodexThreadState {
        try link.read(thread)
    }

    func findIdle(_ thread: String, within: TimeInterval) throws -> CodexIdleWait {
        try link.findIdle(thread, within: within)
    }

    func findLastTurnItems(_ thread: String) throws -> [CodexTurnItem] {
        do {
            return try link.findLastTurnItems(thread)
        } catch {
            guard CodexServiceError.create(from: error) == .closed, let fresh = try? connect() else { throw error }
            link.close()
            link = fresh
            throw error
        }
    }

    func compact(_ thread: String, within: TimeInterval) throws -> CodexCompaction {
        try link.compact(thread, within: within)
    }

    func startTurn(_ thread: String, text: String) throws {
        try link.startTurn(thread, text: text)
    }

    func close() {
        link.close()
    }
}
