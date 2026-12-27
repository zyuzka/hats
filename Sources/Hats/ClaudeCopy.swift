import Foundation

struct ClaudeCopy: Equatable {
    static let versionArguments = [
        "--version",
    ]

    let path: String
    let version: [Int]
    var choice: Int
    var skipped: [SkippedCopy] = []

    static func createEnvironment(for path: String, from own: [String: String]) -> [String: String] {
        let folder = URL(fileURLWithPath: path).deletingLastPathComponent().path
        let others = (own["PATH"] ?? "").split(separator: ":").map(String.init).filter { $0 != folder }
        var environment = own
        environment["PATH"] = others.isEmpty ? folder : folder + ":" + others.joined(separator: ":")

        return environment
    }

    static func findVersion(in text: String) -> [Int]? {
        guard let said = text.split(whereSeparator: \.isWhitespace).first else { return nil }
        let numbers = (said.first == "v" ? said.dropFirst() : said).prefix { $0 != "-" && $0 != "+" }

        return SessionHandoffTargets.getVersion(String(numbers))
    }
}

struct ClaudeCopySearch {
    var best: ClaudeCopy?
    var skipped: [SkippedCopy] = []
    var answered: [String] = []
    var hung: [SkippedCopy] = []

    mutating func add(_ copy: ClaudeCopy) {
        answered.append(copy.path)
        if let best, !best.version.lexicographicallyPrecedes(copy.version) { return }
        best = copy
    }
}

struct ClaudeCopyLimits {
    var version: TimeInterval = 10
    var command: TimeInterval = 10
    var failureKept: Duration = .seconds(60)
}
