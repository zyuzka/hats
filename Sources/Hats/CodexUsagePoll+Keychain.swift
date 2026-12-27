import Foundation

extension CodexUsagePoll {
    private var wait: SlotWait {
        SlotWait(silence: desk.world.keychain.silence, interval: SlotWait.usualInterval)
    }

    func getKeychainStanding(of ids: [String]) -> KeychainStanding {
        KeychainStanding(
            isLiveSlotSilent: false,
            waitingHats: wait.findWaiting(
                ids,
                slot: Slot.codexParked,
                at: desk.world.now()
            )
        )
    }

    func askTheSilentKeychainAgain(
        _ tickets: [CodexTicket],
        worn: String?,
        then: @escaping () -> Void
    ) {
        guard isAnySlotSilent(tickets, worn: worn) else { return }
        askForAPerson(
            tickets,
            worn: worn,
            then: then
        )
    }

    private func askForAPerson(_ tickets: [CodexTicket], worn: String?, then: @escaping () -> Void) {
        let request = { [weak self] in
            guard let self else { return }
            self.start(
                tickets,
                worn: worn,
                personAskedAt: self.desk.world.now(),
                then: then
            )
        }
        if isReading { personsRequest = request } else { request() }
    }

    static func createAsks(
        for due: [CodexTicket],
        worn: String?,
        desk: CodexDesk,
        personAskedAt: Date?
    ) -> [CodexUsageAsk] {
        due.map { ticket in
            let isWorn = ticket.id == worn
            let askedAt = desk.world.now()
            let step = CodexUsageStep.of(
                ticket,
                isWorn: isWorn,
                desk: desk,
                personAskedAt: personAskedAt
            )

            return CodexUsageAsk(
                id: ticket.id,
                step: step,
                isWorn: isWorn,
                askedAt: askedAt
            )
        }
    }

    private func isAnySlotSilent(_ tickets: [CodexTicket], worn: String?) -> Bool {
        let now = desk.world.now()

        return tickets.contains { ticket in
            ticket.id != worn && wait.isSilent(Slot.codexParked(ticket.id), at: now)
        }
    }
}
