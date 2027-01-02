import Foundation

struct CodexUsageSighting: Equatable {
    let reading: CodexUsageReading
    let at: Date
    let source: CodexUsageSource
    var askedAt: Date?
    var isFromASoundAnswer = true

    func isAhead(of other: CodexUsageSighting) -> Bool {
        let provesNoLimits = other.isFromASoundAnswer && other.reading.shown?.isWithoutLimits == true

        return at > other.at && (isFromASoundAnswer || !provesNoLimits)
    }
}

enum CodexUsageNote: Equatable {
    case taken
    case olderThanHeld
    case notSound
}

struct CodexUsageRead: Equatable {
    let id: String
    let sentAt: Date
    let outcome: CodexUsageOutcome
    var isWorn = false
}

enum CodexUsageStep: Equatable {
    case read(token: String, accountID: String)
    case trouble(CodexUsageTrouble)

    static func of(_ data: Data?, refusedRenewal: String?, at now: Date) -> CodexUsageStep {
        guard let data else { return .trouble(.notStored) }
        guard let auth = CodexAuth(data: data), let parts = auth.accessAndAccount else {
            return .trouble(.loginIncomplete)
        }
        if let expiry = auth.accessExpiry, expiry <= now {
            guard let mark = auth.renewalMark, mark != refusedRenewal else { return .trouble(.needsLogin) }

            return .trouble(.awaitingRenewal)
        }

        return .read(token: parts.accessToken, accountID: parts.accountID)
    }

    func getLogin(isWorn: Bool) -> SeenLogin? {
        guard case .read(let token, _) = self else { return nil }

        return SeenLogin(token: token, isWorn: isWorn)
    }

    static func of(
        _ ticket: CodexTicket,
        isWorn: Bool,
        desk: CodexDesk,
        personAskedAt: Date?
    ) -> CodexUsageStep {
        let world = desk.world
        let data: Data?
        do {
            if isWorn {
                data = try world.home.readLive()
            } else {
                guard !ticket.needsSignIn else { return .trouble(.needsLogin) }
                guard !desk.mustWaitForTheSlot(of: ticket, since: personAskedAt ?? .distantPast) else {
                    return .trouble(.loginUnanswered)
                }
                data = try desk.heldOrStored(ticket)
                if personAskedAt != nil {
                    world.keychain.silence.notePersonsRead(of: Slot.codexParked(ticket.id), at: world.now())
                }
            }
        } catch CodexError.notStoredYet {
            data = nil
        } catch {
            return .trouble(error.isASilentKeychain ? .loginUnanswered : .loginUnreadable)
        }
        if isWorn, let owner = data.flatMap(CodexAuth.init(data:))?.owner, owner != ticket.owner {
            return .trouble(.anotherAccountLive)
        }

        return of(data, refusedRenewal: ticket.refusedRenewal, at: world.now())
    }
}

struct CodexUsageBook: Equatable {
    private(set) var sightings: [String: CodexUsageSighting] = [:]
    private(set) var troubles: [String: CodexUsageTrouble] = [:]
    private(set) var pause = RenewalBackoff()
    private(set) var busy: Set<String> = []
    private(set) var logins = SeenLogins()
    private(set) var refusedLogins: Set<String> = []
    private(set) var refusals: [String: CodexRefusals] = [:]
    private(set) var deadLogins: [String: Date] = [:]
    private var troubleBeforeTheSilence: [String: CodexUsageTrouble] = [:]

    @discardableResult
    mutating func note(_ sighting: CodexUsageSighting, for id: String) -> CodexUsageNote {
        if let held = sightings[id], held.isAhead(of: sighting) { return .olderThanHeld }
        guard sighting.isFromASoundAnswer || !hasNoLimits(id) else { return .notSound }
        sightings[id] = sighting
        troubles.removeValue(forKey: id)
        refusedLogins.remove(id)
        refusals.removeValue(forKey: id)
        deadLogins.removeValue(forKey: id)

        return .taken
    }

    mutating func record(
        _ outcome: CodexUsageOutcome,
        for id: String,
        sentAt: Date,
        every interval: TimeInterval,
        isWorn: Bool = false
    ) {
        if case .failed = outcome, let held = sightings[id], held.at > sentAt { return }
        switch outcome {
        case .reading(let reading):
            let sighting = CodexUsageSighting(reading: reading, at: sentAt, source: .wham)
            guard note(sighting, for: id) != .olderThanHeld else { return }
            pause.succeeded(id)
            busy.remove(id)
        case .failed(let trouble):
            if trouble == .loginUnanswered, let earlier = troubles[id], earlier != trouble {
                troubleBeforeTheSilence[id] = earlier
            }
            troubles[id] = trouble
            refusals[id] = getRefusals(of: id, after: trouble)
            if trouble == .busy { busy.insert(id) }
            if trouble == .loginRefused { refusedLogins.insert(id) }
            if !isWorn || !trouble.provesADeadLogin {
                noteWhetherTheLoginIsDead(
                    trouble,
                    for: id,
                    at: sentAt
                )
            }
            guard trouble.pausesTheHat else { return }
            pause.failed(
                id,
                at: sentAt,
                pollingEvery: interval,
                isWorn: isWorn
            )
        }
    }

    mutating func note(_ login: SeenLogin, for id: String) {
        let earlier = troubleBeforeTheSilence.removeValue(forKey: id)
        if troubles[id] == .loginUnanswered { troubles[id] = earlier }
        if logins.isNew(login, for: id) { pause.succeeded(id) }
        if logins.hasANewToken(login, for: id) {
            refusedLogins.remove(id)
            refusals.removeValue(forKey: id)
            if troubles[id] == .loginRefused { troubles.removeValue(forKey: id) }
        }
        logins.note(login, for: id)
    }

    private mutating func noteWhetherTheLoginIsDead(
        _ trouble: CodexUsageTrouble,
        for id: String,
        at now: Date
    ) {
        if trouble.provesADeadLogin {
            deadLogins[id] = now
        } else if trouble != .loginUnreadable, trouble != .loginUnanswered {
            deadLogins.removeValue(forKey: id)
        }
    }

    func hasNoLimits(_ id: String) -> Bool { sightings[id]?.reading.shown?.isWithoutLimits == true }

    func getRoomSeenAt(_ id: String) -> Date? {
        refusedLogins.contains(id) ? .distantPast : sightings[id]?.at
    }

    func getHatWithItsDeadLogin(_ hat: Account, worn: String?) -> Account {
        guard hat.id != worn, !hat.wasRefusedSinceTheLastLogin, let since = deadLogins[hat.id] else { return hat }
        var dead = hat
        dead.authRefusedAt = since

        return dead
    }

    func allowsReading(_ id: String, at now: Date) -> Bool { pause.allows(id, at: now) }

    func hasAGatewaySighting(of id: String, youngerThan age: TimeInterval, at now: Date) -> Bool {
        guard let held = sightings[id], held.source == .gateway else { return false }
        return now.timeIntervalSince(held.at) < age
    }

    mutating func keep(_ ids: Set<String>) {
        sightings = sightings.filter { ids.contains($0.key) }
        troubles = troubles.filter { ids.contains($0.key) }
        troubleBeforeTheSilence = troubleBeforeTheSilence.kept(for: ids)
        busy = busy.filter { ids.contains($0) }
        pause.keep(ids)
        logins.keep(ids)
        refusedLogins = refusedLogins.intersection(ids)
        deadLogins = deadLogins.kept(for: ids)
        refusals = refusals.kept(for: ids)
    }
}
