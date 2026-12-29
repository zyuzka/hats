import Foundation

enum ServiceCommand {
    private static let names: Set<String> = [
        "doctor",
        "install",
        "plugin",
        "plugins",
        "update",
        "upgrade",
    ]
    private static let partsThatHoldConversations: Set<String> = ["eval"]
    private static let flagsOfAConversation: Set<String> = ["-p", "--print"]

    static func mayBe(_ command: String) -> Bool {
        command.split(separator: " ").contains { names.contains(String($0)) }
    }

    static func isOne(_ arguments: [String]?) -> Bool {
        guard let arguments, arguments.count > 1, names.contains(arguments[1]),
              flagsOfAConversation.isDisjoint(with: arguments) else { return false }

        return arguments.count < 3 || !partsThatHoldConversations.contains(arguments[2])
    }
}
