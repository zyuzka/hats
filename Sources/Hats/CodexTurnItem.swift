import Foundation

struct CodexTurnItem: Equatable {
    static let agentMessage = "agentMessage"
    static let finalAnswer = "final_answer"

    let type: String
    let phase: String?

    static func of(_ item: [String: Any]) -> CodexTurnItem {
        CodexTurnItem(type: item["type"] as? String ?? "", phase: item["phase"] as? String)
    }

    var isAFinalAnswer: Bool {
        type == Self.agentMessage && (phase == nil || phase == Self.finalAnswer)
    }
}
