import Foundation

extension AccountStore {
    func capture(into id: String, using configuration: CLIConfiguration) throws {
        try requireReadableIndex()
        guard claudeHats.contains(where: { $0.id == id }) else {
            throw SwitchError.unknownAccount(id)
        }
        let compared = try getComparedLogins(using: configuration, needingTheName: true)
        guard let live = try getLive(in: compared) else {
            throw SwitchError.nothingToCapture
        }
        guard let liveEmail = compared.name.identity.email else {
            throw SwitchError.identityUnknown
        }
        try capture(
            into: id,
            observing: liveEmail,
            credential: live,
            among: compared.stored,
            using: configuration,
            activating: true
        )
    }

    func storeLive(
        _ live: Data,
        into account: Account,
        observing liveEmail: String,
        among logins: StoredLogins,
        using configuration: CLIConfiguration,
        activating: Bool
    ) throws {
        try withOperation {
            try storeInAnOperation(
                live,
                into: account,
                observing: liveEmail,
                among: logins,
                using: configuration
            )
        }
        let what = "storing \(account.display)'s login"
        if activating {
            try setActive(account.id, recording: what)
        } else {
            try recordCompletedChange(what)
        }
        askWhoseTokenIsInTheSlot(
            expecting: account.email,
            of: account.id,
            credential: live,
            at: "capture"
        )
    }

    private func storeInAnOperation(
        _ live: Data,
        into account: Account,
        observing liveEmail: String,
        among logins: StoredLogins,
        using configuration: CLIConfiguration
    ) throws {
        let id = account.id
        let stateFile = configuration.stateFile()
        _ = try stateFile.require()
        let login = try getLoginToKeep(
            of: live,
            for: account,
            among: logins
        )
        try requireNothingHasMoved(from: live, using: configuration)
        let read = stateFile.url.flatMap { CLIState.readIdentity(at: $0) }
        let reading = IdentityReading.of(cliSays: liveEmail, stateFile: read)
        let identity = reading.identity
        Journal.log("capture", [
            "account": account.email,
            "hat": account.shortNumber,
            "payload": Journal.fingerprint(login.kept),
            "stampSays": liveEmail,
            "stampSaysHat": getHatNumber(at: liveEmail),
            "identity": identity?.email ?? "none",
            "identityIgnored": String(read != nil && identity == nil),
            "stateFile": stateFile.journalName,
        ])
        try setLogin(login, label: account.display)
        noteStored(
            id,
            payload: CredentialPayload(raw: login.kept),
            identity: login.isStoredKept && account.identity != nil ? nil : identity,
            disagreement: login.isStoredKept ? account.identityDisagreement : reading.disagreement
        )
        if !login.isStoredKept { noteTheLiveLoginWasClaimed(id) }
    }
}
