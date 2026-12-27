import Foundation

struct SkippedCopy: Equatable {
    static let longestReason = 300

    let path: String
    let reason: String
    let couldNotStart: Bool
    private(set) var earlier: [SkippedCopy] = []

    var text: String { "\(path): \(everyReason)" }
    var everyReason: String { ([reason] + earlier.map(\.text)).joined(separator: "; ") }
    var triedPaths: [String] { earlier.map(\.path) + [path] }

    init(
        path: String,
        reason: String,
        couldNotStart: Bool
    ) {
        self.path = path
        self.reason = String(reason.prefix(Self.longestReason))
        self.couldNotStart = couldNotStart
    }

    func createEntry(following previous: SkippedCopy?) -> SkippedCopy {
        guard let previous else { return self }
        var last = previous
        last.earlier = []
        var entry = self
        entry.earlier = (previous.earlier + [last]).filter { !triedPaths.contains($0.path) } + earlier

        return entry
    }
}

extension [SkippedCopy] {
    func getOnePerFile(_ isSameFile: PathPairTest) -> [SkippedCopy] {
        reduce(into: []) { found, copy in
            let index = found.firstIndex { $0.path == copy.path || isSameFile($0.path, copy.path) }
            let previous = index.map { found.remove(at: $0) }
            found.append(copy.createEntry(following: previous))
        }
    }
}

final class SkippedCopyNotes {
    static let codex = SkippedCopyNotes(operation: "codexCopy.skipped")

    private let operation: String
    private let journal: (String, [String: String]) -> Void
    private let lock = NSLock()
    private var written: [String: String] = [:]

    init(
        operation: String,
        journal: @escaping (String, [String: String]) -> Void = { Journal.log($0, $1) }
    ) {
        self.operation = operation
        self.journal = journal
    }

    func write(_ copy: SkippedCopy) {
        lock.lock()
        defer { lock.unlock() }
        guard written[copy.path] != copy.everyReason else { return }
        written[copy.path] = copy.everyReason
        journal(operation, [
            "path": copy.path,
            "reason": copy.everyReason,
        ])
    }

    func forget(_ path: String) {
        lock.lock()
        defer { lock.unlock() }
        written.removeValue(forKey: path)
    }
}
