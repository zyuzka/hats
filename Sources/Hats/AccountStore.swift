import Foundation

final class AccountStore {
    private(set) var accounts: [Account] = []
    private(set) var activeID: String?
    private(set) var codexActiveID: String?

    let keychain: KeychainWorld

    let system: SystemWorld

    let renewals: HeldRenewals

    init(
        osAccount: String = NSUserName(),
        keychain: KeychainWorld? = nil,
        system: SystemWorld = .real,
        index: URL? = nil,
        renewals: HeldRenewals? = nil,
        fetchingTokenIdentity: @escaping (String) -> ProfileFetch
    ) {
        self.keychain = keychain ?? .real(osAccount: osAccount)
        self.system = system
        if renewals == nil { Journal.log("renew.storeNotShared") }
        self.renewals = renewals ?? HeldRenewals()
        self.fetchingTokenIdentity = fetchingTokenIdentity
        file = AccountsFile(keychain: self.keychain, location: index)
        load()
    }

    static func createLive() -> AccountStore {
        AccountStore(renewals: .shared, fetchingTokenIdentity: { ProfileFetcher.fetch(token: $0) })
    }

    private let file: AccountsFile

    private struct Snapshot {
        let accounts: [Account]
        let activeID: String?
        let codexActiveID: String?
    }

    private var snapshot: Snapshot { Snapshot(accounts: accounts, activeID: activeID, codexActiveID: codexActiveID) }

    private func restore(_ snapshot: Snapshot) {
        (accounts, activeID, codexActiveID) = (snapshot.accounts, snapshot.activeID, snapshot.codexActiveID)
    }

    private(set) var hasUnsavedChanges = false

    var lastLiveRead: LiveRead?

    var operation: LoginOperation?

    private var unclaimedMismatch = NoteOnChange()

    let turns = ClaudeTurns()

    let identityQueue = DispatchQueue(label: "hats.identity-from-token")

    var fetchingTokenIdentity: (String) -> ProfileFetch

    var journaling: (String, [String: String]) -> Void = { Journal.log($0, $1) }

    var findRememberedLogin: () -> WornLogin? = { nil }

    func recordCompletedChange(_ what: String) throws {
        do {
            try save()
        } catch {
            hasUnsavedChanges = true
            throw SwitchError.notRecorded(what, cause: error.localizedDescription)
        }
    }

    private func persist(orRestore snapshot: Snapshot) throws {
        do {
            try save()
        } catch {
            restore(snapshot)
            throw error
        }
    }

    func requireReadableIndex() throws {
        if let reason = indexUnusable { throw reason }
    }

    func capture(
        into id: String,
        observing liveEmail: String,
        credential live: Data,
        among logins: StoredLogins,
        using configuration: CLIConfiguration,
        activating: Bool
    ) throws {
        guard let account = claudeHats.first(where: { $0.id == id }) else {
            throw SwitchError.unknownAccount(id)
        }
        guard Account.sameAddress(liveEmail, account.email) else {
            throw SwitchError.identityMismatch(expected: account.email, actual: liveEmail)
        }
        try requireNotStoredUnderAnotherHat(
            live,
            statedAs: account.email,
            among: logins
        )
        try storeLive(
            live,
            into: account,
            observing: liveEmail,
            among: logins,
            using: configuration,
            activating: activating
        )
    }

    func setActive(_ id: String, recording what: String) throws {
        activeID = id
        try recordCompletedChange(what)
    }

    func noteActivated(_ id: String, target: Account) throws {
        activeID = id
        if let index = accounts.firstIndex(where: { $0.id == id }) {
            accounts[index].lastActivatedAt = Date()
        }
        try recordCompletedChange("the switch to \(target.display)")
    }

    func noteStored(
        _ id: String,
        payload: CredentialPayload,
        identity: CLIIdentity?,
        disagreement: IdentityDisagreement? = nil
    ) {
        guard let index = accounts.firstIndex(where: { $0.id == id }) else { return }
        accounts[index].hasStoredCredentials = true
        accounts[index].refreshExpiresAt = payload.oauth?.refreshExpires
        accounts[index].accessExpiresAt = payload.accessExpires
        accounts[index].identityDisagreement = disagreement
        if let identity { accounts[index].identity = identity }
        hasUnsavedChanges = true
    }

    func noteTheLiveLoginWasClaimed(_ id: String) {
        guard let index = accounts.firstIndex(where: { $0.id == id }) else { return }
        accounts[index].authRefusedAt = nil
        hasUnsavedChanges = true
    }

    @discardableResult
    func setRenewed(_ renewals: [String: RenewedLogin]) -> Set<String> {
        var taken: Set<String> = []
        for (id, login) in renewals {
            guard let index = accounts.firstIndex(where: { $0.id == id }) else { continue }
            guard accounts[index].allowsARenewalFor(login.account) else {
                Journal.log("renew.wrongAccount", [
                    "expected": accounts[index].email,
                    "said": login.account ?? "-",
                    "hat": String(id.prefix(8)),
                ])
                continue
            }
            accounts[index] = accounts[index].afterARenewal(login)
            taken.insert(id)
        }
        guard !taken.isEmpty else { return [] }
        hasUnsavedChanges = true
        do {
            try recordCompletedChange("a renewed login")
        } catch {
            Journal.log("renew.notRecorded", ["reason": error.localizedDescription])
        }

        return taken
    }

    func noteExchanged(_ marks: [String: [String]]) {
        for (id, exchanged) in marks {
            guard let index = accounts.firstIndex(where: { $0.id == id }) else { continue }
            accounts[index] = accounts[index].afterExchanging(exchanged)
        }
        do {
            try recordCompletedChange("the logins Hats exchanged")
        } catch {
            journaling("renew.exchangeNotRecorded", ["reason": error.localizedDescription])
        }
    }

    func noteAuthObservation(refused: Set<String>, accepted: Set<String>, at now: Date = Date()) {
        takeTheRenewalNews()
        let changes = AuthObservation.changes(in: claudeHats, refused: refused, accepted: accepted, at: now)
        guard !changes.isEmpty else { return }
        for change in changes {
            guard let index = accounts.firstIndex(where: { $0.id == change.id }) else { continue }
            accounts[index].authRefusedAt = change.refusedAt
            Journal.log(change.journalEvent, ["account": change.display])
        }
        hasUnsavedChanges = true
        do {
            try recordCompletedChange("an authorization observation")
        } catch {
            Journal.log("auth.observationNotRecorded", ["reason": error.localizedDescription])
        }
    }

    @discardableResult
    func reconcileWithLiveLogin(
        claiming claim: CredentialClaim,
        using configuration: CLIConfiguration,
        activating: Bool
    ) throws -> ReconcileOutcome {
        try requireReadableIndex()
        let compared = try getComparedLogins(using: configuration)
        let email: String
        switch compared.name.identity {
        case .unreadable:
            return .identityUnreadable
        case .loggedOut:
            return .nobodyLoggedIn
        case .account(let live):
            email = live
        }

        let live: Data
        lastLiveRead = LiveRead(compared.live, inSlot: configuration.credentialService)
        switch LiveSlotReading(compared.live) {
        case .unsettled(let outcome):
            return outcome
        case .credential(let data):
            live = data
        }

        guard let match = claudeHats.first(
            where: { Account.sameAddress($0.email, email) }) else {
            guard claim.allowsDiscovery(of: email, credential: live) else {
                Journal.log("reconcile.credentialNotClaimed", [
                    "account": email,
                    "known": "no",
                    "live": Journal.fingerprint(live),
                ])
                return .credentialUnclaimed
            }
            let isRefused = isRefusedAsAnotherHats(
                live,
                statedAs: email,
                among: compared.stored
            )
            guard !isRefused else { return .credentialUnclaimed }
            try requireNothingHasMoved(from: live, using: configuration)
            let account = try add(email: email, browser: nil)
            try storeLive(
                live,
                into: account,
                observing: email,
                among: compared.stored,
                using: configuration,
                activating: activating
            )
            return .reconciled(account: email, changed: true)
        }

        if match.hasStoredCredentials && match.identity != nil {
            let stored = try getStoredLogin(of: match, among: compared.stored)
            if stored != live, claim.allows(account: match.email, credential: live) {
                try capture(
                    into: match.id,
                    observing: email,
                    credential: live,
                    among: compared.stored,
                    using: configuration,
                    activating: activating
                )
                return .reconciled(account: email, changed: true)
            }
            if stored != live {
                let observation = "\(match.email) \(Journal.fingerprint(live)) \(Journal.fingerprint(stored))"
                if unclaimedMismatch.shouldWrite(observation) {
                    Journal.log("reconcile.credentialNotClaimed", [
                        "account": match.email,
                        "live": Journal.fingerprint(live),
                        "stored": Journal.fingerprint(stored),
                    ])
                }
                guard claim.allowsAnUnclaimedMismatch else { return .credentialUnclaimed }
            } else {
                unclaimedMismatch.clear()
            }
            let changed = activating && activeID != match.id
            if changed || hasUnsavedChanges {
                try requireNothingHasMoved(from: live, using: configuration)
                if activating { activeID = match.id }
                try recordCompletedChange("the account list")
            }
            return .reconciled(account: email, changed: changed)
        }
        guard claim.allowsDiscovery(of: match.email, credential: live) else {
            Journal.log("reconcile.credentialNotClaimed", [
                "account": match.email,
                "known": "yes, without stored credentials",
                "live": Journal.fingerprint(live),
            ])
            return .credentialUnclaimed
        }
        let isRefused = isRefusedAsAnotherHats(
            live,
            statedAs: match.email,
            among: compared.stored
        )
        guard !isRefused else { return .credentialUnclaimed }
        try capture(
            into: match.id,
            observing: email,
            credential: live,
            among: compared.stored,
            using: configuration,
            activating: activating
        )
        return .reconciled(account: email, changed: true)
    }

    @discardableResult
    func pruneOrphanedCredentials() -> Int {
        guard indexUnusable == nil else { return 0 }
        let parked: [String]
        do {
            parked = try keychain.parkedAccountIDs()
        } catch {
            Journal.log("prune.skipped", ["reason": error.localizedDescription])
            return 0
        }
        let known = Set(accounts.map(\.id))
        var removed = 0
        for id in parked where !known.contains(id) && !keychain.mustWait(Slot.parked(id), at: Date()) {
            let payload = try? keychain.read(Slot.parked(id))
            if (try? keychain.deleteParked(id: id)) != nil {
                Journal.log("prune.orphan", [
                    "id": String(id.prefix(8)),
                    "payload": Journal.fingerprint(payload ?? nil),
                ])
                removed += 1
            }
        }
        return removed
    }

    func add(email: String, browser: BrowserChoice?) throws -> Account {
        try requireReadableIndex()
        guard let address = Account.storableAddress(email) else {
            throw SwitchError.blankAddress
        }
        let before = snapshot
        if let existing = claudeHats.first(
            where: { Account.sameAddress($0.email, address) }) {
            throw SwitchError.duplicateEmail(existing.display)
        }
        let account = Account(id: UUID().uuidString, email: address, browser: browser)
        accounts.append(account)
        try persist(orRestore: before)
        operation?.noteAdded(account)
        return account
    }

    func beginLogin(
        _ id: String,
        from copy: ClaudeCopy,
        using configuration: CLIConfiguration
    ) throws -> SignInCommand {
        try requireReadableIndex()
        guard let account = claudeHats.first(where: { $0.id == id }) else {
            throw SwitchError.unknownAccount(id)
        }
        guard let browser = account.browser, browser.overridesBrowser else {
            throw SwitchError.noBrowser(account.display)
        }
        let command = try SignInCommand.of(
            executable: copy.path,
            email: account.email,
            browser: account.browser,
            environment: configuration.getEnvironment(replacingIn: system.ownEnvironment())
        )
        try parkTheLiveLoginBeforeSigningIn(account, using: configuration)
        try persist(orRestore: snapshot)

        return command
    }

    func setVacation(
        _ id: String,
        on: Bool,
        at now: Date
    ) throws {
        try requireReadableIndex()
        guard let index = accounts.firstIndex(where: { $0.id == id }) else {
            throw SwitchError.unknownAccount(id)
        }
        let was = accounts[index].vacationSince
        guard (was != nil) != on else { return }
        let before = snapshot
        accounts[index].vacationSince = on ? now : nil
        try persist(orRestore: before)
        journaling("hat.vacation", HatJournalLine.vacation(hat: id, on: on, since: on ? now : was))
    }

    func commit(_ change: (inout [Account], inout String?) throws -> Void) throws {
        try requireReadableIndex()
        let before = snapshot
        do {
            try change(&accounts, &codexActiveID)
        } catch {
            restore(before)
            throw error
        }
        try persist(orRestore: before)
    }

    private(set) var indexUnusable: SwitchError?

    private func load() {
        switch file.load() {
        case .contents(let contents):
            accounts = contents.accounts
            activeID = contents.activeID
            codexActiveID = contents.codexActiveID
            keychain.adoptLegacyParked(ids: claudeHats.map(\.id)) { Journal.log($0, $1) }
        case .nothingYet:
            break
        case .unusable(let reason):
            indexUnusable = reason
        }
    }

    private func save() throws {
        if let reason = indexUnusable { throw reason }
        try file.save(AccountsFile.Contents(
            accounts: accounts,
            activeID: activeID,
            codexActiveID: codexActiveID
        ))
        hasUnsavedChanges = false
    }
}
