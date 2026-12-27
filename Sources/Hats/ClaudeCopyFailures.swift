struct ClaudeCopyFailures {
    private var reasons: [String: SkippedCopy] = [:]
    private var installed: [String] = []
    private var skipped: [SkippedCopy] = []

    var paths: Set<String> { Set(reasons.keys) }

    var everyRefusal: [SkippedCopy] {
        installed.compactMap { path in skipped.first { $0.path == path } ?? reasons[path] }
    }

    var hasEveryCopy: Bool { everyRefusal.count == installed.count }

    func find(_ path: String) -> SkippedCopy? { reasons[path] }

    mutating func add(_ copy: SkippedCopy) { reasons[copy.path] = copy }

    mutating func remove(_ path: String) { reasons.removeValue(forKey: path) }

    mutating func removeAll() { reasons.removeAll() }

    mutating func noteSearch(of paths: [String], skipping: [SkippedCopy]) {
        installed = paths
        skipped = skipping
    }
}
