import Foundation

struct ClaudeCopy: Equatable {
    let path: String
    let version: [Int]
    let choice: Int

    static func createEnvironment(for path: String, from own: [String: String]) -> [String: String] {
        let folder = URL(fileURLWithPath: path).deletingLastPathComponent().path
        let others = (own["PATH"] ?? "").split(separator: ":").map(String.init).filter { $0 != folder }
        var environment = own
        environment["PATH"] = ([folder] + others).joined(separator: ":")

        return environment
    }
}

struct ClaudeCopyLimits {
    var version: TimeInterval = 5
    var command: TimeInterval = 10
    var failureKept: Duration = .seconds(60)
}
