import Foundation

struct LiveCredential: Equatable {
    let hat: String
    let fingerprint: String
}

struct LastPoll: Equatable {
    let at: Date
    let liveSlot: String?
    let configuration: CLIConfiguration?
}

struct AnswerTime: Equatable {
    let askedAt: Date
    let readAt: Date
}

struct UsagePollBatch {
    var readings: [String: UsageReading] = [:]
    var answered: [String: AnswerTime] = [:]
    var troubles: [String: UsageTrouble] = [:]
    var refused: Set<String> = []
    var refusedWhileParked: Set<String> = []
    var waiting: Set<String> = []
    var renewals: [String: RenewedLogin] = [:]
    var liveCredential: LiveCredential?
    var configuration: CLIConfiguration?
    var liveSlot: String?
    var liveLogin: LiveLoginSighting?
    var logins: [String: SeenLogin] = [:]
    var owners = LoginOwners()
    var ownerships: [String: LoginOwnership] = [:]
    var unanswered: [String: String] = [:]
    var namedInThisPoll: Set<String> = []
    var provenOwn: Set<String> = []
    var mustRereadTheName = false
    var refusalsKnown: [String: Int] = [:]
    var parkedSlots: Set<String> = []
    var refreshTokens: [String: String] = [:]
    var loginSizes: [String: MeasuredLogin] = [:]

    var troublesOfTheWornLogin: [String: UsageTrouble] {
        logins.filter(\.value.isWorn).keys.reduce(into: [:]) { troubles, id in
            guard case .anothers(let owner, let hat)? = ownerships[id] else { return }
            troubles[id] = .wornLoginIsAnothers(owner, isAHat: hat != nil)
        }
    }

    func getBatchWithoutTheAnswersAboutAnother() -> UsagePollBatch {
        var batch = self
        for id in troublesOfTheWornLogin.keys {
            batch.readings.removeValue(forKey: id)
            batch.answered.removeValue(forKey: id)
            batch.troubles.removeValue(forKey: id)
            batch.refused.remove(id)
            batch.liveCredential = nil
        }

        return batch
    }

    func getAnswerTimes(orAllAt landed: Date) -> [String: AnswerTime] {
        readings.keys.reduce(into: answered) { times, id in
            times[id] = times[id] ?? AnswerTime(askedAt: landed, readAt: landed)
        }
    }

    mutating func refuse(_ id: String, asTheLoginOf owner: String) {
        renewals.removeValue(forKey: id)
        readings.removeValue(forKey: id)
        answered.removeValue(forKey: id)
        refusedWhileParked.remove(id)
        waiting.remove(id)
        troubles[id] = .anothersLogin(owner)
    }

    mutating func record(_ outcome: UsageFetch, for id: String, isWearing: Bool) {
        if let reading = outcome.reading { readings[id] = reading }
        if let trouble = outcome.trouble { troubles[id] = .fetchFailed(trouble) }
        if outcome.refusedAuthorization {
            if isWearing { refused.insert(id) } else { refusedWhileParked.insert(id) }
        }
        if outcome.needsAWait { waiting.insert(id) }
    }

    mutating func dropTheLiveLogin(of hat: String?) {
        liveSlot = nil
        liveLogin = nil
        liveCredential = nil
        guard let hat else { return }
        readings.removeValue(forKey: hat)
        answered.removeValue(forKey: hat)
        troubles.removeValue(forKey: hat)
        ownerships.removeValue(forKey: hat)
        refused.remove(hat)
        if !waiting.contains(hat) { logins.removeValue(forKey: hat) }
    }

    mutating func keepOnly(_ hats: Set<String>) {
        if let hat = liveLogin?.hat, !hats.contains(hat) { liveLogin = nil }
        readings = readings.kept(for: hats)
        answered = answered.kept(for: hats)
        troubles = troubles.kept(for: hats)
        ownerships = ownerships.kept(for: hats)
        loginSizes = loginSizes.kept(for: hats)
        logins = logins.kept(for: hats.union(waiting))
        refused.formIntersection(hats)
        refusedWhileParked.formIntersection(hats)
    }

    mutating func noteTheSize(of login: Data, storedFor id: String, in world: UsageWorld) {
        guard let liveSlot = configuration?.credentialService else { return }
        loginSizes[id] = MeasuredLogin(
            size: world.measure(liveSlot, login),
            fingerprint: Journal.fingerprint(login)
        )
    }

    mutating func setLiveCredential(
        from token: String,
        of id: String,
        isWearing: Bool
    ) {
        guard isWearing else { return }
        liveCredential = LiveCredential(hat: id, fingerprint: GatewayCredential.fingerprint(token))
    }
}
