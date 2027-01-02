import Foundation

extension AccountStore {
    var claudeHats: [Account] { accounts.filter(\.isClaude) }

    var codexHats: [Account] { accounts.filter { $0.wornTool == .codex } }

    var lastWornAddress: String? {
        claudeHats.first { $0.id == activeID }.map { $0.identity?.email ?? $0.email }
    }

    func remove(_ id: String, forgettingIn settings: AppSettings, save: (AppSettings) -> Void) throws {
        defer {
            if !accounts.contains(where: { $0.id == id }) {
                var left = settings
                left.forgetInTheSwitches(id)
                save(left)
            }
        }
        try remove(id)
    }

    func remove(_ id: String) throws {
        try requireReadableIndex()
        let hat = accounts.first(where: { $0.id == id })
        let isCodex = hat?.wornTool == .codex
        if isCodex {
            guard id != codexActiveID || codexHats.count == 1 else { throw SwitchError.cannotRemoveActive }
        } else {
            guard id != activeID else { throw SwitchError.cannotRemoveActive }
            guard claudeHats.count > 1 else { throw SwitchError.cannotRemoveLast }
        }
        let slot = isCodex ? Slot.codexParked(id) : Slot.parked(id)
        let payload: Data? = try? keychain.read(slot)
        let display = hat?.display ?? id
        try commit { accounts, codexActiveID in
            accounts.removeAll { $0.id == id }
            if codexActiveID == id { codexActiveID = nil }
        }
        if isCodex { mayHoldCodexOrphans = true }
        var deletionError: Error?
        do {
            if isCodex {
                try keychain.delete(slot)
            } else {
                try keychain.deleteParked(id: id)
            }
        } catch {
            deletionError = error
        }
        journaling("remove", HatJournalLine.removal(hat: id, payload: payload, deletionError: deletionError))
        if let deletionError {
            throw SwitchError.credentialNotDeleted(display, cause: deletionError.localizedDescription)
        }
    }

    func update(_ account: Account) throws {
        try requireReadableIndex()
        guard accounts.contains(account) else { return }
        try commit { accounts, _ in
            guard let index = accounts.firstIndex(of: account) else { return }
            accounts[index].name = account.name
            accounts[index].browser = account.browser
        }
    }
}
