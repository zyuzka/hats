import AppKit

final class AutoSwitchWatch {
    typealias Hats = [(id: String, isWearing: Bool)]
    typealias Batch = UsagePollBatch

    private let osAccount: String
    private let queue = DispatchQueue(label: "hats.usage", qos: .utility)
    private var timer: DispatchSourceTimer?
    private var inFlight = false
    private var pending: (hats: Hats, source: PollSource)?
    private var pollStartedAt: Date?
    private var mustAskTheWornHat = false
    private var isRepeated = false
    private var liveLoginBeforeTheRepeat: SeenLogin?
    private var waitOfALiveToken: TokenWait?
    private var personAskedAt: Date?
    private var provider: (() -> Hats)?
    private let wakes: NotificationCenter
    private var wakeObserver: NSObjectProtocol?
    private var wakePoll: DispatchWorkItem?

    private(set) var readings: [String: UsageReading] = [:]
    private(set) var parked = ParkedRises()
    private(set) var withoutLimits = HatsWithoutLimits()
    private(set) var readAt: [String: Date] = [:]
    private(set) var troubles: [String: UsageTrouble] = [:]
    private var troublesOfTheHats: [String: UsageTrouble] = [:]
    private(set) var backoff = RenewalBackoff()
    private(set) var logins = SeenLogins()
    private(set) var memory = LoginMemory()
    private var ownerships: [String: LoginOwnership] = [:]
    private(set) var refusedWhileParked: Set<String> = []
    private(set) var deadWhileParked: Set<String> = []
    private(set) var missed = MissedPolls()
    private(set) var freshInTheLastPoll: Set<String> = []
    private(set) var weeklyEverRead: Set<String> = []
    private(set) var liveCredential: LiveCredential?
    private(set) var liveLogin: LiveLoginSighting?
    private(set) var lastPoll: LastPoll?
    private(set) var lastLiveSlot: String?
    private(set) var aliveAt: Date?

    var interval: TimeInterval = 300
    static let afterAWake: TimeInterval = 25

    var wakeDelay: TimeInterval = AutoSwitchWatch.afterAWake
    var clock: () -> Date = Date.init
    var silence = KeychainSilence.shared
    var renewals = HeldRenewals.shared
    var makeWorld: (String) -> UsageWorld = { UsageWorld.real(keychain: .real(osAccount: $0)) }
    var getStanding: (_ polled: CLIConfiguration?, _ live: LiveLoginState?) -> ShownLogin.Standing = { _, _ in .same }
    var hasSyncedTheShownLogin: () -> Bool = { false }
    var rememberedLogin: () -> WornLogin? = { nil }
    var journaling: (String, [String: String]) -> Void = { Journal.log($0, $1) }
    var knownHats: () -> [Account] = {
        Journal.log("usage.ownersUnchecked")

        return []
    }
    var onReadings: ([String: UsageReading]) -> Void = { _ in Journal.log("usage.readingsIgnored") }
    var onAuthObservation: (Set<String>, Set<String>) -> Void = { _, _ in Journal.log("usage.authIgnored") }
    var onRenewals: ([String: RenewedLogin]) -> Set<String> = { _ in
        Journal.log("usage.renewalsIgnored")

        return []
    }

    init(osAccount: String = NSUserName(), wakes: NotificationCenter) {
        self.osAccount = osAccount
        self.wakes = wakes
    }

    func start(hats: @escaping () -> Hats) {
        stop()
        provider = hats
        let timer = DispatchSource.makeTimerSource(queue: .main)
        timer.schedule(deadline: .now() + 2, repeating: interval)
        timer.setEventHandler { [weak self] in self?.poll(hats(), from: .timer) }
        timer.resume()
        self.timer = timer
        wakeObserver = wakes.addObserver(
            forName: NSWorkspace.didWakeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in self?.pollAfterTheWake(hats) }
    }

    private func pollAfterTheWake(_ hats: @escaping () -> Hats) {
        wakePoll?.cancel()
        let poll = DispatchWorkItem { [weak self] in self?.poll(hats(), from: .outOfBand) }
        wakePoll = poll
        DispatchQueue.main.asyncAfter(deadline: .now() + wakeDelay, execute: poll)
    }

    func stop() {
        timer?.cancel()
        timer = nil
        if let wakeObserver { wakes.removeObserver(wakeObserver) }
        wakeObserver = nil
        wakePoll?.cancel()
        wakePoll = nil
    }

    func poll(
        _ hats: Hats,
        from source: PollSource,
        since openedAt: Date? = nil,
        knowing live: LiveRead? = nil
    ) {
        if source == .usageHeaders, inFlight || !isRepeated {
            mustAskTheWornHat = true
            waitOfALiveToken = nil
        }
        if source == .person { personAskedAt = openedAt ?? clock() }
        guard !inFlight else {
            pending = (hats, source)
            return
        }
        inFlight = true
        let osAccount = osAccount
        let makeWorld = makeWorld
        let started = clock()
        pollStartedAt = started
        var allowed = backoff.allowing(hats.map(\.id), at: started)
        if mustAskTheWornHat { allowed.formUnion(hats.filter(\.isWearing).map(\.id)) }
        mustAskTheWornHat = false
        let logins = logins
        let tokenWait = waitOfALiveToken
        memory.hats = knownHats()
        let memory = memory
        let renewals = renewals
        let remembered = rememberedLogin()
        let slotWait = SlotWait(silence: silence, interval: interval)
        let personAskedAt = personAskedAt
        self.personAskedAt = nil
        queue.async { [weak self, allowed] in
            var world = makeWorld(osAccount)
            world.memory = memory
            world.renewals = renewals
            world.remembered = remembered
            world.mayAsk = { id, login in
                guard tokenWait?.isHoldingBack(login, at: started) != true else { return false }

                return allowed.contains(id) || logins.isNew(login, for: id)
            }
            Self.setTheWait(
                slotWait,
                of: &world,
                personAskedAt: personAskedAt,
                knowing: live
            )
            let batch = Self.fetched(hats, world: world)
            if personAskedAt != nil {
                Self.askTheParkedSlotOfTheWornHat(
                    in: hats,
                    world: world,
                    wait: slotWait
                )
            }
            DispatchQueue.main.async { self?.landed(batch, polled: hats, from: source) }
        }
    }

    func forgetTheMissedPolls() { missed.forget() }

    static func readingsAfterAPoll(
        _ existing: [String: UsageReading],
        keeping ids: Set<String>,
        batch: Batch
    ) -> [String: UsageReading] {
        existing.kept(for: ids)
            .filter { batch.troubles[$0.key]?.keepsAnEarlierReading ?? true }
            .merging(batch.readings) { _, new in new }
    }

    static func getWeeklyEverRead(
        _ existing: Set<String>,
        keeping ids: Set<String>,
        batch: Batch
    ) -> Set<String> {
        existing.intersection(ids).union(batch.readings.filter { $0.value.weekly != nil }.keys)
    }

    func landed(_ batch: Batch, polled: Hats, from source: PollSource) {
        var batch = batch.getBatch(respecting: memory)
        let taken = batch.renewals.isEmpty ? [] : onRenewals(batch.renewals)
        let renewed = taken.subtracting(batch.refusedWhileParked)
        if !renewed.isEmpty { onAuthObservation([], renewed) }
        memory.take(batch)
        let wasRepeated = isRepeated
        isRepeated = false
        let mustSync = !wasRepeated && isStillOf(polled)
            && (getStanding(batch.configuration, batch.liveLogin?.state) != .same || batch.mustRereadTheName)
        let hasSynced = mustSync && hasSyncedTheShownLogin()
        inFlight = false
        guard timer != nil else {
            pending = nil
            return
        }
        let worn = polled.first(where: \.isWearing)?.id
        let live = worn.flatMap { batch.logins[$0] }
        let now = provider?() ?? polled
        let isElsewhere = getStanding(batch.configuration, batch.liveLogin?.state) == .elsewhere
        let haveTheHatsMoved = Self.shape(now) != Self.shape(polled)
        let isANewLoginOfAnother = wasRepeated && batch.mustRereadTheName && live != liveLoginBeforeTheRepeat
        let mustDrop = isElsewhere || (wasRepeated && haveTheHatsMoved) || isANewLoginOfAnother
        let mustRepeat = !wasRepeated && (haveTheHatsMoved || (isElsewhere && hasSynced))
        if mustDrop || mustRepeat, let worn, let live, batch.waiting.contains(worn) {
            waitOfALiveToken = TokenWait(
                fingerprint: live.fingerprint,
                until: (pollStartedAt ?? clock())
                    .addingTimeInterval(interval * (1 - RenewalBackoff.earlyByAPartOfAPoll))
            )
        }
        if mustDrop {
            dropTheNumberOfAnother(metBy: batch, under: worn)
            batch.dropTheLiveLogin(of: worn)
        }
        if wasRepeated, haveTheHatsMoved {
            let places = Set(Self.shape(now))
            batch.keepOnly(Set(polled.filter { places.contains("\($0.id):\($0.isWearing)") }.map(\.id)))
        }
        if mustRepeat {
            Journal.log("usage.pollDiscarded", [
                "reason": isElsewhere
                    ? "it began in another configuration than that of the shown name"
                    : "the hats moved while it ran",
            ])
            pending = nil
            if mustSync {
                noteWhatTheDiscardedPollMet(
                    batch,
                    polled: polled,
                    now: now
                )
            }
            isRepeated = true
            liveLoginBeforeTheRepeat = mustSync ? live : nil
            poll(now, from: source)
            return
        }
        book(
            batch,
            polled: polled,
            now: now,
            from: source
        )
        if let pending {
            self.pending = nil
            poll(pending.hats, from: pending.source)
        }
    }

    private func book(
        _ batch: Batch,
        polled: Hats,
        now: Hats,
        from source: PollSource
    ) {
        dropTheReadingsOfAnothersLogins(batch, polled: polled)
        noteTheOutcomes(of: batch)
        let ids = Set(polled.map(\.id))
        readings = Self.readingsAfterAPoll(readings, keeping: ids, batch: batch)
        weeklyEverRead = Self.getWeeklyEverRead(weeklyEverRead, keeping: ids, batch: batch)
        liveCredential = Self.getLiveCredential(
            after: batch,
            keeping: liveCredential,
            polled: polled
        )
        let fresh = Set(batch.readings.keys)
        let stamp = clock()
        lastPoll = LastPoll(
            at: stamp,
            liveSlot: batch.liveSlot,
            configuration: batch.configuration
        )
        lastLiveSlot = batch.liveSlot ?? lastLiveSlot
        let answeredAt = Self.stamps(for: fresh, at: stamp).merging(batch.readAt) { _, answered in answered }
        readAt = readAt.kept(for: ids).merging(answeredAt) { _, new in new }
        if let worn = polled.first(where: \.isWearing)?.id, let answered = answeredAt[worn] { aliveAt = answered }
        parked = parked.settled(
            after: PollObservation(
                readings: readings,
                fresh: fresh,
                worn: Set(polled.filter(\.isWearing).map(\.id)),
                ids: ids
            ),
            at: stamp
        )
        noteTheWornHat(polled, fresh: fresh, from: source, at: stamp)
        backoff.keep(ids)
        logins.keep(ids)
        forgetWhatNoHatHolds(among: ids)
        noteTheOwnerships(of: batch, among: ids)
        withoutLimits.note(batch.readings, ownerships: ownerships, among: ids)
        noteTheLiveLogin(batch.liveLogin)
        refusedWhileParked = refusedWhileParked.intersection(ids)
            .subtracting(fresh)
            .union(batch.refusedWhileParked)
        let troublesBefore = troubles
        troublesOfTheHats = troublesOfTheHats.kept(for: ids.subtracting(fresh))
            .merging(batch.troubles.filter { $0.value != .credentialUnanswered }) { _, new in new }
        troubles = troublesOfTheHats.merging(batch.troubles) { _, new in new }
        for change in UsageObservation.changes(from: troublesBefore, to: troubles, polled: ids) {
            Journal.log(change.journalEvent, change.details)
        }
        noteTheDeadLogins(now, batch: batch)
        onAuthObservation(batch.refused.union(deadWhileParked), fresh)
        onReadings(readings)
    }

    private func noteTheOutcomes(of batch: Batch) {
        noteTheLogins(of: batch)
        Self.noteOutcomes(
            into: &backoff,
            batch: batch,
            every: interval,
            at: pollStartedAt ?? clock()
        )
    }

    private func dropTheReadingsOfAnothersLogins(_ batch: Batch, polled: Hats) {
        for id in ownerships.filter(\.value.isAnothers).keys {
            let isTakenOff = logins.getLogin(of: id)?.isWorn == true
                && polled.contains { $0.id == id && !$0.isWearing }
            let hasANewToken = batch.logins[id].map { logins.hasANewToken($0, for: id) } ?? false
            if isTakenOff || hasANewToken { dropTheReading(of: id) }
        }
    }

    private func dropTheReading(of id: String) {
        readings.removeValue(forKey: id)
        readAt.removeValue(forKey: id)
    }

    private func dropTheNumberOfAnother(metBy batch: Batch, under worn: String?) {
        guard let worn, batch.ownerships[worn]?.isAnothers == true,
              batch.logins[worn] == logins.getLogin(of: worn) else { return }
        dropTheReading(of: worn)
    }

    private func noteWhatTheDiscardedPollMet(_ batch: Batch, polled: Hats, now: Hats) {
        dropTheNumberOfAnother(metBy: batch, under: polled.first(where: \.isWearing)?.id)
        let met = batch.getOutcomes(
            movedFrom: polled.first(where: \.isWearing)?.id,
            to: now.first(where: \.isWearing)?.id
        )
        noteTheOutcomes(of: met)
        troublesOfTheHats.merge(met.troubles.filter { $0.value != .credentialUnanswered }) { _, new in new }
        noteTheDeadLogins(now, batch: met)
        let stillParked = Set(polled.filter { !$0.isWearing }.map(\.id))
            .intersection(now.filter { !$0.isWearing }.map(\.id))
        refusedWhileParked.formUnion(batch.refusedWhileParked.intersection(stillParked))
        readings = readings.filter { id, _ in
            !stillParked.contains(id) || met.troubles[id]?.keepsAnEarlierReading ?? true
        }
    }

    private func noteTheLogins(of batch: Batch) {
        for (id, login) in batch.logins {
            if logins.isNew(login, for: id) { backoff.succeeded(id) }
            if logins.hasANewToken(login, for: id) {
                refusedWhileParked.remove(id)
                ownerships.removeValue(forKey: id)
            }
            logins.note(login, for: id)
        }
    }

    private func noteTheDeadLogins(_ polled: Hats, batch: Batch) {
        let parked = Set(polled.filter { !$0.isWearing }.map(\.id))
        deadWhileParked = deadWhileParked.intersection(parked)
            .subtracting(batch.readings.keys)
            .subtracting(batch.troubles.keys)
            .union(parked.filter { batch.troubles[$0]?.provesADeadLogin == true })
    }

    private func noteTheWornHat(_ polled: Hats, fresh: Set<String>, from source: PollSource, at stamp: Date) {
        freshInTheLastPoll = fresh
        missed = missed.settled(
            wearing: polled.first(where: \.isWearing)?.id,
            fresh: fresh,
            from: source,
            every: interval,
            at: stamp
        )
    }

    static func noteOutcomes(into backoff: inout RenewalBackoff,
                             batch: Batch,
                             every interval: TimeInterval,
                             at now: Date) {
        for id in batch.renewals.keys { backoff.succeeded(id) }
        for id in batch.readings.keys where !batch.waiting.contains(id) { backoff.succeeded(id) }
        for (id, trouble) in batch.troubles {
            guard case .renewalFailed = trouble else { continue }
            backoff.failed(id, at: now, pollingEvery: interval)
        }
        for id in batch.waiting {
            backoff.failed(
                id,
                at: now,
                pollingEvery: interval,
                isWorn: batch.logins[id]?.isWorn ?? false
            )
        }
    }

    var roseWhileParked: [String: Int] { parked.rises }

    func getRoomSeenAt(_ id: String) -> Date? {
        refusedWhileParked.contains(id) ? .distantPast : readAt[id]
    }

    static func shape(_ hats: Hats) -> [String] { hats.map { "\($0.id):\($0.isWearing)" } }

    static func stamps<Keys: Sequence>(for ids: Keys, at date: Date) -> [String: Date] where Keys.Element == String {
        Dictionary(uniqueKeysWithValues: ids.map { ($0, date) })
    }
}

extension AutoSwitchWatch {
    func setRefusal(of id: String, after error: Error) -> RefusalMark {
        guard case SwitchError.storedLoginIsAnothers(_, let owner) = error else { return .notMarked }
        guard let login = logins.getLogin(of: id), login.hasAToken, !login.isWorn else {
            journaling("usage.refusalNotMarked", [
                "hat": String(id.prefix(8)),
                "reason": "no poll has read the stored login of this hat",
            ])
            return .notMarked
        }
        let mark = memory.setRefused(id, holding: login.fingerprint, asTheLoginOf: owner)
        let before = troubles
        troublesOfTheHats[id] = .anothersLogin(owner)
        troubles[id] = .anothersLogin(owner)
        readings.removeValue(forKey: id)
        for change in UsageObservation.changes(from: before, to: troubles, polled: [id]) {
            journaling(change.journalEvent, change.details)
        }
        deadWhileParked.insert(id)
        onAuthObservation([id], [])

        return mark
    }

    var hatsWithAnothersLogin: Set<String> {
        let owned = ownerships.filter { $0.value.isAnothers }.keys
        let refused = troubles.filter(\.value.isAboutAnothersLogin).keys

        return Set(owned).union(refused)
    }

    var hatsWithoutALoginOfTheirOwn: Set<String> {
        parkedHatsWithAnothersLogin.union(troubles.filter(\.value.provesADeadLogin).keys)
    }

    var parkedHatsWithAnothersLogin: Set<String> {
        hatsWithAnothersLogin.filter { logins.getLogin(of: $0)?.isWorn == false }
    }

    private func forgetWhatNoHatHolds(among ids: Set<String>) {
        memory.keepOnly(logins)
        for slot in renewals.setKept(only: Set(ids.map(Slot.parked))) {
            journaling("renew.heldDropped", ["reason": "the hat is gone", "slot": slot])
        }
    }

    private func isStillOf(_ polled: Hats) -> Bool {
        guard timer != nil, let now = provider?() else { return false }

        return Self.shape(now) == Self.shape(polled)
    }

    private func noteTheLiveLogin(_ seen: LiveLoginSighting?) {
        liveLogin = seen
        if let hat = seen?.hat, ownerships[hat]?.isOfAnotherAccount == true { liveLogin?.hat = nil }
    }

    private func noteTheOwnerships(of batch: Batch, among ids: Set<String>) {
        ownerships = ownerships.kept(for: ids)
        for (id, ownership) in batch.ownerships where ownerships[id] != ownership {
            ownerships[id] = ownership
            guard var details = ownership.journalDetails else { continue }
            details["hat"] = String(id.prefix(8))
            details["login"] = batch.logins[id]?.fingerprint
            details["worn"] = String(batch.logins[id]?.isWorn ?? false)
            journaling("usage.loginOwner", details)
        }
    }
}
