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

struct UsagePollBatch {
    var readings: [String: UsageReading] = [:]
    var readAt: [String: Date] = [:]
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

    mutating func refuse(_ id: String, asTheLoginOf owner: String) {
        renewals.removeValue(forKey: id)
        readings.removeValue(forKey: id)
        readAt.removeValue(forKey: id)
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
        readAt.removeValue(forKey: hat)
        troubles.removeValue(forKey: hat)
        ownerships.removeValue(forKey: hat)
        refused.remove(hat)
        if !waiting.contains(hat) { logins.removeValue(forKey: hat) }
    }

    mutating func keepOnly(_ hats: Set<String>) {
        if let hat = liveLogin?.hat, !hats.contains(hat) { liveLogin = nil }
        readings = readings.kept(for: hats)
        readAt = readAt.kept(for: hats)
        troubles = troubles.kept(for: hats)
        ownerships = ownerships.kept(for: hats)
        logins = logins.kept(for: hats.union(waiting))
        refused.formIntersection(hats)
        refusedWhileParked.formIntersection(hats)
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
