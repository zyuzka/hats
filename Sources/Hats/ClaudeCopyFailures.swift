struct ClaudeCopyFailures {
    private struct Mark {
        let copy: SkippedCopy
        let madeAt: ContinuousClock.Instant
    }

    let kept: Duration
    var isRoundOpen = false
    private var marks: [String: Mark] = [:]

    init(kept: Duration) { self.kept = kept }

    func find(_ file: String) -> SkippedCopy? { marks[file]?.copy }

    func getGroups(of installed: [InstalledCLI], justFailed: String?) -> [[InstalledCLI]] {
        let others = installed.filter { $0.file != justFailed }.map(getRest)
        let recent = others.filter { isFresh($0.file) }
        guard justFailed != nil else {
            return [
                others.filter { !isFresh($0.file) },
                recent,
            ]
        }

        return [
            others.filter { marks[$0.file] == nil },
            others.filter { marks[$0.file] != nil && !isFresh($0.file) },
            recent,
            installed.filter { $0.file == justFailed }.map(getRest),
        ]
    }

    mutating func add(_ copy: SkippedCopy, file: String) {
        marks[file] = Mark(copy: copy.createEntry(following: find(file)), madeAt: .now)
    }

    mutating func remove(_ file: String) { marks.removeValue(forKey: file) }

    mutating func removeAll() {
        marks.removeAll()
        isRoundOpen = false
    }

    mutating func dropOutdated(installed: [InstalledCLI], except justFailed: String?) {
        let files = installed.map(\.file)
        marks = marks.filter { file, _ in files.contains(file) && isStillCounted(file, justFailed: justFailed) }
    }

    private func getRest(of cli: InstalledCLI) -> InstalledCLI {
        find(cli.file).flatMap { cli.findUntried(after: [$0]) } ?? cli
    }

    private func isStillCounted(_ file: String, justFailed: String?) -> Bool {
        isRoundOpen || isFresh(file) || file == justFailed
    }

    private func isFresh(_ file: String) -> Bool {
        marks[file].map { $0.madeAt.duration(to: .now) < kept } ?? false
    }
}
