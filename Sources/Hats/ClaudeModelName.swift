import Foundation

enum ClaudeModelName {
    static let pattern = "\\Aclaude-[a-z0-9.-]{1,60}\\z"
    static let tailPattern = "(-[0-9]{8})?(\\[[^\\]]*\\])?\\z"
    static let millionByNamePattern = "\\Aclaude-(?!fable-)[a-z]+-([6-9]|[1-9][0-9])(-|\\z)"

    static func isName(_ text: String) -> Bool {
        text.range(of: pattern, options: .regularExpression) != nil
    }

    static func isOfAMillionByName(_ name: String) -> Bool {
        name.range(of: millionByNamePattern, options: .regularExpression) != nil
    }

    static func getBase(_ name: String) -> String {
        name.replacingOccurrences(of: tailPattern, with: "", options: .regularExpression)
    }

    static func getFamily(_ name: String) -> String? {
        let parts = name.split(separator: "-")

        return parts.count > 1 ? String(parts[1]) : nil
    }
}
