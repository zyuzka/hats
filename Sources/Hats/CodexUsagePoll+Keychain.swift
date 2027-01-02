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
        _ hats: @escaping () -> (tickets: [CodexTicket], worn: String?),
        then: @escaping () -> Void
    ) {
        guard isAnySlotSilent(hats().tickets, worn: hats().worn) else { return }
        let request = { [weak self] in
            guard let self else { return }
            let now = hats()
            self.start(
                now.tickets,
                worn: now.worn,
                personAskedAt: self.desk.world.now(),
                then: then
            )
        }
        if isReading { personsRequest = request } else { request() }
    }

    static func askTheParkedSlot(ofTheWorn worn: String, desk: CodexDesk) {
        let slot = Slot.codexParked(worn)
        let (keychain, now) = (desk.world.keychain, desk.world.now())
        guard keychain.mustWait(slot, at: now), (try? keychain.read(slot)) != nil else { return }
        keychain.silence.notePersonsRead(of: slot, at: now)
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
            let slot = Slot.codexParked(ticket.id)

            return ticket.id == worn
                ? desk.world.keychain.mustWait(slot, at: now)
                : wait.isSilent(slot, at: now)
        }
    }
}
