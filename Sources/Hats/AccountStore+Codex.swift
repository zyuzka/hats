import Foundation

struct CodexNewHat {
    let name: String?
    let email: String
    let browser: BrowserChoice?
}

extension AccountStore {
    func codexTicket(_ hat: Account, at now: Date = Date()) -> CodexTicket? {
        hat.codexTicket(at: now)
    }

    var codexTickets: [CodexTicket] { codexHats.compactMap { codexTicket($0) } }

    func checkCodexLogin(_ data: Data, expecting email: String) throws -> CodexIdentity {
        guard let auth = CodexAuth(data: data) else { throw CodexError.notChatGPT }
        switch auth.problem {
        case .notChatGPT, .notJSON: throw CodexError.notChatGPT
        case .noTokens, .noOwner: throw CodexError.noOwner
        case nil: break
        }
        guard let identity = auth.identity else { throw CodexError.noOwner }
        guard let said = identity.email, Account.sameAddress(said, email) else {
            throw CodexError.wrongAccount(expected: email, actual: identity.email ?? "an account without an address")
        }

        return identity
    }

    func addCodexHat(_ wanted: CodexNewHat, login data: Data, isLive: Bool, at now: Date = Date()) throws -> Account {
        try requireReadableIndex()
        guard let address = Account.storableAddress(wanted.email) else { throw SwitchError.blankAddress }
        let identity = try checkCodexLogin(data, expecting: address)
        if let same = codexHats.first(where: { $0.codexOwner == identity.owner }) {
            throw CodexError.duplicateOwner(same.title)
        }
        var hat = Account(id: UUID().uuidString, email: address, browser: wanted.browser, name: wanted.name)
        hat.tool = .codex
        let couldHoldOrphans = mayHoldCodexOrphans
        mayHoldCodexOrphans = true
        try keychain.writeVerified(data, to: Slot.codexParked(hat.id), label: hat.title)
        hat = hat.withCodexLogin(data, identity: identity, at: now)
        do {
            try commit { accounts, codexActiveID in
                accounts.append(hat)
                if isLive { codexActiveID = hat.id }
            }
        } catch {
            try? keychain.delete(Slot.codexParked(hat.id))
            throw error
        }
        mayHoldCodexOrphans = couldHoldOrphans
        Journal.log("codex.hat.added", [
            "hat": String(hat.id.prefix(8)),
            "plan": identity.plan ?? "-",
            "live": String(isLive),
            "payload": Journal.fingerprint(data),
        ])

        return hat
    }

    func checkCodexRelogin(_ id: String, login data: Data) throws -> CodexTicket {
        guard let hat = codexHats.first(where: { $0.id == id }), let owner = hat.codexOwner else {
            throw CodexError.notACodexHat(id)
        }
        let identity = try checkCodexLogin(data, expecting: hat.email)
        guard identity.owner == owner else { throw CodexError.notTheSameOwner(hat.title) }

        return CodexTicket(
            id: id,
            owner: owner,
            title: hat.title,
            needsSignIn: false,
            refusedRenewal: hat.refusedRenewal,
            refusedAt: hat.authRefusedAt
        )
    }

    func noteCodexLogin(_ id: String, login data: Data, signedIn: Bool, at now: Date = Date()) {
        guard let auth = CodexAuth(data: data), let identity = auth.identity else { return }
        let isFreed = !signedIn && codexHats.contains { $0.id == id && $0.isFreedFromTheRefusal(by: auth) }
        let isRecorded = record("a Codex login") { accounts, _ in
            guard let index = accounts.firstIndex(where: { $0.id == id }) else { return }
            accounts[index] = accounts[index].withCodexLogin(data, identity: identity, at: signedIn ? now : nil)
        }
        guard isFreed, isRecorded else { return }
        journaling("codex.refusalCleared", ["hat": JournalPrivacy.getShortNumber(id)])
    }

    func noticeCodexLive(_ live: Data?) {
        let auth = live.flatMap(CodexAuth.init(data:))
        let hat = auth?.owner.flatMap { owner in codexHats.first { $0.codexOwner == owner } }
        let worn = hat?.id
        if let live, let auth, let hat, hat.isFreedFromTheRefusal(by: auth) {
            noteCodexLogin(hat.id, login: live, signedIn: false)
        }
        let hasMoved = worn != codexActiveID
        guard hasMoved || hasUnsavedChanges else { return }
        if hasMoved { Journal.log("codex.wornNoticed", ["hat": worn.map { String($0.prefix(8)) } ?? "none"]) }
        record("the worn Codex hat") { _, codexActiveID in codexActiveID = worn }
        if codexActiveID != worn { keepInMemory(codexWorn: worn) }
    }

    func noteCodexWorn(_ id: String, at now: Date = Date()) throws {
        guard codexHats.contains(where: { $0.id == id }) else { return }
        do {
            try commit { accounts, codexActiveID in
                codexActiveID = id
                guard let index = accounts.firstIndex(where: { $0.id == id }) else { return }
                accounts[index].lastActivatedAt = now
            }
        } catch {
            keepInMemory(codexWorn: id)
            throw error
        }
    }

    func noteTheQuit(of desk: CodexDesk, at now: Date = Date()) {
        noteCodexRenewals(desk.findLostAnswers(), at: now)
        let unmarked = Set(codexHats.filter { $0.refusedRenewal == nil }.map(\.id))
        let unfinished = desk.refusals.findUnfinished().filter { unmarked.contains($0.id) }
        noteCodexRenewals(unfinished.map { .needsSignIn($0.id, $0.login) }, at: now)
    }

    func noteCodexRenewals(_ results: [CodexRenewed], at now: Date = Date()) {
        for result in results {
            switch result {
            case .renewed(let id, let data):
                noteCodexLogin(id, login: data, signedIn: false)
            case .needsSignIn(let id, let refused):
                guard let index = accounts.firstIndex(where: { $0.id == id }) else { continue }
                let marked = accounts[index].afterARefusal(of: refused.mark, at: now)
                guard marked.authRefusedAt != accounts[index].authRefusedAt
                    || marked.refusedRenewal != accounts[index].refusedRenewal else { continue }
                record("a refused Codex login") { accounts, _ in accounts[index] = marked }
            case .failed, .notSaved:
                continue
            }
        }
    }

    @discardableResult
    func record(_ what: String, _ change: (inout [Account], inout String?) -> Void) -> Bool {
        do {
            try commit(change)
            return true
        } catch {
            Journal.log("codex.notRecorded", ["what": what, "reason": error.localizedDescription])
            return false
        }
    }
}
