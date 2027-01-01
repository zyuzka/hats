import Foundation

enum CodexUsageSource: String, Equatable {
    case wham
    case gateway
}

final class CodexUsagePoll {
    static let interval: TimeInterval = 60

    let desk: CodexDesk
    var log: (String, [String: String]) -> Void = { Journal.log($0, $1) }
    private(set) var book = CodexUsageBook()
    private(set) var isReading = false
    private(set) var loggedUnknown: [String: Set<Int>] = [:]
    private var kept: Set<String> = []
    var personsRequest: (() -> Void)?

    init(desk: CodexDesk) { self.desk = desk }

    func poll(_ tickets: [CodexTicket], worn: String?, then: @escaping () -> Void) {
        start(
            tickets,
            worn: worn,
            personAskedAt: nil,
            then: then
        )
    }

    func start(
        _ tickets: [CodexTicket],
        worn: String?,
        personAskedAt: Date?,
        then: @escaping () -> Void
    ) {
        let world = desk.world
        let now = world.now()
        keep(Set(tickets.map(\.id)))
        let due = tickets.filter { ticket in
            !book.hasAGatewaySighting(
                of: ticket.id,
                youngerThan: Self.interval,
                at: now
            )
        }
        let asked = book
        guard !isReading, !due.isEmpty || personAskedAt != nil else { return }
        isReading = true
        let runUsage = world.runUsage ?? { $0() }
        let send = world.sendUsage ?? world.send
        world.run { [weak self, desk] in
            if personAskedAt != nil, let worn { Self.askTheParkedSlot(ofTheWorn: worn, desk: desk) }
            let asks = Self.createAsks(
                for: due,
                worn: worn,
                desk: desk,
                personAskedAt: personAskedAt
            )
            runUsage {
                let reads = asks.filter { asked.allowsAsking($0, at: now) }.map { ask in
                    Self.perform(
                        ask,
                        now: world.now,
                        send: send
                    )
                }
                let land = { (reads: [CodexUsageRead]) in
                    world.onMain { self?.land(reads, of: asks, isForAPerson: personAskedAt != nil, then: then) }
                }
                guard reads.contains(where: \.isARefusedLogin) else { return land(reads) }
                world.run { land(Self.dropRefusalsOfReplacedLogins(reads, of: asks, for: due, desk: desk)) }
            }
        }
    }

    private func land(
        _ reads: [CodexUsageRead],
        of asks: [CodexUsageAsk],
        isForAPerson: Bool,
        then: () -> Void
    ) {
        isReading = false
        let troubles = book.troubles
        for ask in asks where kept.contains(ask.id) { noteTheLogin(of: ask) }
        for read in reads where kept.contains(read.id) { record(read) }
        if isForAPerson || !reads.isEmpty || troubles != book.troubles { then() }
        let next = personsRequest
        personsRequest = nil
        next?()
    }

    private func noteTheLogin(of ask: CodexUsageAsk) {
        guard let login = ask.login else { return }
        book.note(login, for: ask.id)
    }

    static func perform(
        _ ask: CodexUsageAsk,
        now: () -> Date,
        send: (URLRequest) -> (status: Int, body: Data?)
    ) -> CodexUsageRead {
        switch ask.step {
        case .trouble(let trouble):
            return CodexUsageRead(
                id: ask.id,
                sentAt: ask.askedAt,
                outcome: .failed(trouble),
                isWorn: ask.isWorn
            )
        case .read(let token, let accountID):
            let sentAt = now()
            let reply = send(CodexUsageFetch.request(token: token, accountID: accountID))
            let outcome = CodexUsageFetch.outcome(status: reply.status, body: reply.body)

            return CodexUsageRead(
                id: ask.id,
                sentAt: sentAt,
                outcome: outcome,
                isWorn: ask.isWorn
            )
        }
    }

    func record(_ read: CodexUsageRead) {
        if case .reading(let reading) = read.outcome { noteUnknownWindows(of: reading, for: read.id) }
        let wasBusy = book.busy.contains(read.id)
        book.record(
            read.outcome,
            for: read.id,
            sentAt: read.sentAt,
            every: Self.interval,
            isWorn: read.isWorn
        )
        guard !wasBusy, book.busy.contains(read.id) else { return }
        log("codexUsage.busy", ["hat": String(read.id.prefix(8)), "status": "429"])
    }

    @discardableResult
    func note(_ sighting: CodexUsageSighting, for id: String) -> CodexUsageNote {
        noteUnknownWindows(of: sighting.reading, for: id)
        return book.note(sighting, for: id)
    }

    func keep(_ ids: Set<String>) {
        kept = ids
        book.keep(ids)
        loggedUnknown = loggedUnknown.filter { ids.contains($0.key) }
    }

    private func noteUnknownWindows(of reading: CodexUsageReading, for id: String) {
        for window in reading.unknownWindows where loggedUnknown[id, default: []].insert(window.minutes).inserted {
            log("codexUsage.unknownWindow", [
                "hat": String(id.prefix(8)),
                "minutes": String(window.minutes),
                "percent": String(window.percent),
            ])
        }
    }
}
