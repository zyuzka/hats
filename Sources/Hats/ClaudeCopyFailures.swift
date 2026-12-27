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
        let others = installed.filter { $0.file != justFailed }
        let unmarked = others.filter { marks[$0.file] == nil }
        let old = others.filter { marks[$0.file] != nil && !isFresh($0.file) }
        let fresh = others.filter { isFresh($0.file) }
        guard justFailed != nil else { return [others.filter { !isFresh($0.file) }, fresh] }

        return [
            unmarked,
            old,
            fresh,
            installed.filter { $0.file == justFailed },
        ]
    }

    mutating func add(_ copy: SkippedCopy, file: String) {
        marks[file] = Mark(copy: copy, madeAt: .now)
    }

    mutating func remove(_ file: String) { marks.removeValue(forKey: file) }

    mutating func removeAll() {
        marks.removeAll()
        isRoundOpen = false
    }

    mutating func dropOutdated(installed: [InstalledCLI], except justFailed: String?) {
        marks = marks.filter { file, _ in
            installed.contains { $0.file == file } && (isRoundOpen || isFresh(file) || file == justFailed)
        }
    }

    private func isFresh(_ file: String) -> Bool {
        marks[file].map { $0.madeAt.duration(to: .now) < kept } ?? false
    }
}
