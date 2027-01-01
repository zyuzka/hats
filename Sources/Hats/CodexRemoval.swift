import Foundation

struct CodexRemoval: Equatable {
    let losesTheLogin: Bool
    let isSignedInToIt: Bool
    let hasOtherHats: Bool

    static func of(_ hat: Account, in store: AccountStore, home: CodexHome, at now: Date) -> CodexRemoval? {
        guard hat.wornTool == .codex else { return nil }
        let slot = Slot.codexParked(hat.id)
        let stored = store.keychain.mustWait(slot, at: now) ? nil : try? store.keychain.read(slot)
        let live = home.readTheLoginInUse().flatMap { $0.owner == hat.codexOwner ? $0 : nil }

        return CodexRemoval(
            losesTheLogin: isTheOnlyCopy(stored.flatMap(CodexAuth.init(data:)), besides: live),
            isSignedInToIt: live != nil,
            hasOtherHats: store.codexHats.contains { $0.id != hat.id }
        )
    }

    private static func isTheOnlyCopy(_ stored: CodexAuth?, besides live: CodexAuth?) -> Bool {
        guard let live else { return true }
        guard let stored, stored.renewalMark != live.renewalMark else { return false }
        guard let storedAt = stored.lastRefresh, let liveAt = live.lastRefresh else { return true }

        return storedAt > liveAt
    }
}

extension HatRowState {
    func canBeRemoved(among rows: [HatRowState]) -> Bool {
        tool == .codex || (!isWearing && rows.contains { $0.tool == tool && $0.id != id })
    }
}

extension HatsCopy {
    static func removing(_ hat: Account, codex: CodexRemoval?) -> HatPrompt {
        var text = ["Its stored login is deleted from this Mac."]
        if codex?.losesTheLogin == true {
            text.append("It is the only copy Hats knows of: ~/.codex/auth.json does not hold this login. "
                + "To use the account in Hats again, add the hat and sign in.")
        } else {
            text.append("You can add the hat again later.")
        }
        if codex?.isSignedInToIt == true {
            text.append("Codex stays signed in to this account: Hats does not change ~/.codex/auth.json.")
        }
        if codex?.isSignedInToIt == true, codex?.hasOtherHats == true {
            text.append("Until you add this account again or run codex logout, Hats cannot put another Codex "
                + "hat on, and Codex threads that go through the gateway get an error.")
        }

        return HatPrompt(
            title: "Remove \(hat.title)?",
            text: text.joined(separator: " "),
            buttons: ["Remove", "Cancel"]
        )
    }
}
