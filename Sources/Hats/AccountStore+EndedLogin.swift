import Foundation

struct LoginToLeave {
    let expected: String?
    let ended: Account?

    static func anyOf(_ expected: String?) -> LoginToLeave { LoginToLeave(expected: expected, ended: nil) }
}

struct SpentLogin {
    let owner: Account?
    let stated: String?
}

extension AccountStore {
    func hasSwitched(
        to id: String,
        afterTheEndOf worn: String,
        meters: MeterReading,
        targetMeters: MeterReading,
        using configuration: CLIConfiguration
    ) throws -> Bool {
        guard let hat = claudeHats.first(where: { $0.id == worn }) else { throw SwitchError.unknownAccount(worn) }
        try requireReadableIndex()

        return try withOperation {
            try hasSwitchedInAnOperation(
                to: id,
                leaving: LoginToLeave(expected: hat.email, ended: hat),
                meters: (meters, targetMeters),
                using: configuration
            )
        }
    }

    func requireStillEnded(_ live: Data?, leaving: LoginToLeave, using configuration: CLIConfiguration) throws {
        guard leaving.ended != nil, !LiveLoginState.of(live, at: Date()).isSpent else { return }

        throw SwitchError.liveMoved(getLiveIdentity(using: configuration).email ?? "another login")
    }

    func findSpentLogin(in seen: LoginsBeforeTheSwitch, leaving: LoginToLeave) throws -> SpentLogin? {
        guard LiveLoginState.of(seen.live, at: Date()).isSpent else { return nil }
        guard leaving.ended != nil || (seen.live != nil && leaving.expected == nil) else { return nil }
        let stated = getLiveIdentity(using: seen.configuration).email
        if let ended = leaving.ended {
            if let stated, !Account.sameAddress(stated, ended.email) { throw SwitchError.liveMoved(stated) }

            return SpentLogin(owner: ended, stated: stated)
        }
        guard stated == nil else { return nil }

        return SpentLogin(owner: try findOwnerOfTheServices(in: seen), stated: nil)
    }

    private func findOwnerOfTheServices(in seen: LoginsBeforeTheSwitch) throws -> Account? {
        let named = seen.configuration.stateFile().url.flatMap { CLIState.readIdentity(at: $0) }?.email
        guard let named else { return claudeHats.first { $0.id == activeID } }
        if let hat = claudeHats.first(where: { Account.sameAddress($0.email, named) }) { return hat }
        guard let live = seen.live, !CredentialPayload(raw: live).mcpKeys.isEmpty else { return nil }

        throw SwitchError.outgoingUnknown(named)
    }

    func hasPutOn(_ seen: LoginsBeforeTheSwitch, over spent: SpentLogin, leaving: LoginToLeave) throws -> Bool {
        let stateFile = seen.configuration.stateFile()
        let isTheSameHat = spent.owner?.id == seen.target.id
        if isTheSameHat, try hasPutOnTheStored(seen, statedIn: stateFile) { return true }
        try requireOwnLogin(
            seen,
            ownedBy: nil,
            among: getStoredLogins(knowing: [seen.target.id: seen.incoming])
        )
        do {
            try replaceTheLive(
                seen,
                ownedBy: isTheSameHat ? nil : spent.owner.map { LiveLoginOwner($0, by: .name) },
                namedAs: spent.stated,
                statedIn: stateFile
            )
        } catch SwitchError.liveChangedDuringTheCheck where leaving.ended != nil {
            throw SwitchError.liveMoved(getLiveIdentity(using: seen.configuration).email ?? "another login")
        }

        return true
    }

    func storeTheServices(of outgoing: LoginToKeep, knowing payload: CredentialPayload) throws {
        guard !payload.mcpKeys.isEmpty else { return }
        journaling("park.servicesOnly", ["owner": outgoing.hat.email])
        try setLogin(outgoing, label: "\(outgoing.hat.display)'s connected services")
    }
}
