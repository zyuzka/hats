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

    private var unclaimedMismatch = NoteOnChange()

    let identityQueue = DispatchQueue(label: "hats.identity-from-token")

    var fetchingTokenIdentity: (String) -> ProfileFetch

    var journaling: (String, [String: String]) -> Void = { Journal.log($0, $1) }

    private func recordCompletedChange(_ what: String) throws {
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

    func capture(into id: String, using configuration: CLIConfiguration) throws {
        try requireReadableIndex()
        guard claudeHats.contains(where: { $0.id == id }) else {
            throw SwitchError.unknownAccount(id)
        }
        guard let live = try keychain.read(configuration.credentialService) else {
            throw SwitchError.nothingToCapture
        }
        guard let liveEmail = getLiveIdentity(using: configuration).email else {
            throw SwitchError.identityUnknown
        }
        try capture(into: id, observing: liveEmail, credential: live, using: configuration)
    }

    func capture(
        into id: String,
        observing liveEmail: String,
        credential live: Data,
        using configuration: CLIConfiguration
    ) throws {
        guard let account = claudeHats.first(where: { $0.id == id }) else {
            throw SwitchError.unknownAccount(id)
        }
        guard Account.sameAddress(liveEmail, account.email) else {
            throw SwitchError.identityMismatch(expected: account.email, actual: liveEmail)
        }
        try requireNotStoredUnderAnotherHat(live, statedAs: account.email)
        try storeLive(
            live,
            into: account,
            observing: liveEmail,
            using: configuration
        )
    }

    func storeLive(
        _ live: Data,
        into account: Account,
        observing liveEmail: String,
        using configuration: CLIConfiguration
    ) throws {
        let id = account.id
        let stateFile = configuration.stateFile()
        _ = try stateFile.require()
        let read = stateFile.url.flatMap { CLIState.readIdentity(at: $0) }
        let reading = IdentityReading.of(cliSays: liveEmail, stateFile: read)
        let identity = reading.identity
        Journal.log("capture", [
            "account": account.email,
            "payload": Journal.fingerprint(live),
            "stampSays": liveEmail,
            "identity": identity?.email ?? "none",
            "identityIgnored": String(read != nil && identity == nil),
            "stateFile": stateFile.journalName,
        ])
        _ = try writeVerified(live, to: Slot.parked(id), label: account.display)
        noteStored(
            id,
            payload: CredentialPayload(raw: live),
            identity: identity,
            disagreement: reading.disagreement
        )
        noteTheLiveLoginWasClaimed(id)
        activeID = id
        try recordCompletedChange("storing \(account.display)'s login")
        askWhoseTokenIsInTheSlot(
            expecting: account.email,
            credential: live,
            at: "capture"
        )
    }

    func noteActivated(_ id: String, target: Account) throws {
        activeID = id
        if let index = accounts.firstIndex(of: target) {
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

    func noteAuthObservation(refused: Set<String>, accepted: Set<String>, at now: Date = Date()) {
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
        observing identity: LiveIdentity,
        claiming claim: CredentialClaim,
        using configuration: CLIConfiguration
    ) throws -> ReconcileOutcome {
        try requireReadableIndex()
        let email: String
        switch identity {
        case .unreadable:
            return .identityUnreadable
        case .loggedOut:
            return .nobodyLoggedIn
        case .account(let live):
            email = live
        }

        let live: Data
        let now = liveSlotNow(inSlot: configuration.credentialService)
        lastLiveRead = LiveRead(now, inSlot: configuration.credentialService)
        switch LiveSlotReading(now) {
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
            guard !isRefusedAsAnotherHats(live, statedAs: email) else { return .credentialUnclaimed }
            let account = try add(email: email, browser: nil)
            try storeLive(
                live,
                into: account,
                observing: email,
                using: configuration
            )
            return .reconciled(account: email, changed: true)
        }

        if match.hasStoredCredentials && match.identity != nil {
            let stored = try keychain.read(Slot.parked(match.id))
            if stored != live, claim.allows(account: match.email, credential: live) {
                try capture(into: match.id, observing: email, credential: live, using: configuration)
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
            let changed = activeID != match.id
            activeID = match.id
            if changed || hasUnsavedChanges {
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
        guard !isRefusedAsAnotherHats(live, statedAs: match.email) else { return .credentialUnclaimed }
        try capture(into: match.id, observing: email, credential: live, using: configuration)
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
        return account
    }

    func beginLogin(_ id: String, using configuration: CLIConfiguration) throws -> SignInCommand {
        try requireReadableIndex()
        guard let account = claudeHats.first(where: { $0.id == id }) else {
            throw SwitchError.unknownAccount(id)
        }
        guard let browser = account.browser, browser.overridesBrowser else {
            throw SwitchError.noBrowser(account.display)
        }
        let command = try SignInCommand.of(
            executable: system.copyForSignIn([]).path,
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
