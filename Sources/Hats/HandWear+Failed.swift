import Foundation

extension HandWear {
    static func failedLine(_ hat: String, on tool: Tool, because error: Error) -> [String: String]? {
        guard !hasItsOwnLine(error) else { return nil }

        return [
            "hat": JournalPrivacy.getShortNumber(hat),
            "reason": JournalPrivacy.getHidden(text: error.localizedDescription),
            "tool": toolName(tool),
        ]
    }

    private static func hasItsOwnLine(_ error: Error) -> Bool {
        if error is WornButNotSaved || error is HatLoginTooLarge || error is PreviousLoginTooLarge { return true }
        switch error as? SwitchError {
        case .loginOfAnotherOwner, .rollbackFailed, .liveSlotMovedDuringRollback, .liveSlotUnreadableDuringRollback:
            return true
        default:
            return false
        }
    }
}
