import Foundation

extension HatsCopy {
    static let codexNotSwitchedTitle = "Hats did not switch the Codex hat"
    static let codexLimitPassedOnTitle = "Codex was told about a limit"
    static let codexPairsTitle = "Hats switches between these hats of different organizations without asking"
    static let codexPairRemove = "Remove"
    static let codexHatThatIsGone = "a hat that is gone"

    static func getCodexMoveTitle(from: String?, to: String) -> String {
        from.map { "Switch Codex from \($0) to \(to)?" } ?? "Switch Codex to \(to)?"
    }

    static func getCodexMoveText(from: String?, to: String) -> String {
        let why = from.map { "\($0) and \(to) are accounts of different organizations." }
            ?? "No Codex hat is on, so Hats cannot tell which account the open conversations went to."

        return "\(why) The open Codex conversations go on under \(to), and Codex sends each of them whole, "
            + "from its first message, to that account."
    }

    static func getCodexMoveButton(_ answer: CodexMoveAnswer) -> String {
        switch answer {
        case .once: return "Switch"
        case .always: return "Switch and don't ask again for these two hats"
        case .cancel: return "Cancel"
        }
    }

    static func getOthersOfAnotherOrganization(_ hats: [HatOfAnotherOrganization]) -> String {
        let titles = hats.map(\.title)
        let hasRoom = hats.contains(where: \.isKnownToHaveRoom)
        guard titles.count > 1, let last = titles.last else {
            let only = titles.joined()
            return (hasRoom ? "\(only) has room." : "\(only) may have room, but Hats has no recent number for it.")
                + " Its account is of another organization, so Hats does not switch to it by itself. "
                + "To switch, click \(only) in the Hats menu."
        }
        let named = "\(titles.dropLast().joined(separator: ", ")) and \(last)"

        return (hasRoom ? "\(named) have room." : "\(named) may have room, but Hats has no recent numbers for them.")
            + " Their accounts are of other organizations, so Hats does not switch to them by itself. "
            + "To switch, click one of them in the Hats menu."
    }

    static func getCodexRoomElsewhere(
        _ limit: CodexLimitReached,
        _ hats: [HatOfAnotherOrganization]
    ) -> (String, String) {
        let told = "Codex was told about the limit of \(limit.refusedBy). "
        let others = getOthersOfAnotherOrganization(hats)
        guard limit.hasMoved else { return (codexNotSwitchedTitle, told + others) }

        return (codexLimitPassedOnTitle, told + "\(limit.worn) is on now. " + others)
    }

    static func getCodexLimit(
        _ limit: CodexLimitReached,
        withRoom hats: [HatOfAnotherOrganization]
    ) -> (String, String) {
        guard hats.isEmpty else { return getCodexRoomElsewhere(limit, hats) }
        let said = getCodexAllAtLimit(passingOver: limit.passedOver)
        guard !limit.notAllowed.isEmpty else { return said }
        let titles = limit.notAllowed.map(\.title)

        return (codexNoOtherHasRoomTitle, "\(said.1) Hats did not try \(titles.joined(separator: ", ")): another "
            + "organization, and no room by the last usage numbers.")
    }

    static func getCodexPairsNotSaved(_ reason: String) -> String {
        "Hats could not save its settings, so this list may be different when Hats starts again: \(reason)"
    }
}
