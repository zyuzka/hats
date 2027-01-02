import Foundation

struct ClaudeCopy: Equatable {
    static let versionArguments = [
        "--version",
    ]

    let path: String
    let file: String
    let version: [Int]
    var choice: Int
    var skipped: [SkippedCopy] = []
    var passedOver: SkippedCopy?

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
    var installed: [InstalledCLI] = []
    var best: ClaudeCopy?
    var skipped: [SkippedCopy] = []
    var passedOver: [SkippedCopy] = []

    func findSkipped(_ cli: InstalledCLI) -> SkippedCopy? {
        skipped.first { cli.links.contains($0.path) }
    }

    mutating func add(_ copy: ClaudeCopy) {
        if let link = copy.passedOver { passedOver.append(link) }
        if let best, !best.version.lexicographicallyPrecedes(copy.version) { return }
        best = copy
    }
}

struct ClaudeCopyLimits {
    var version: TimeInterval = 10
    var command: TimeInterval = 10
    var failureKept: Duration = .seconds(60)
}
