import Foundation

struct LiveRead {
    let slot: String
    let value: Data?
}

extension LiveRead {
    init?(_ now: LiveSlotNow, inSlot slot: String) {
        switch now {
        case .holding(let data): self.init(slot: slot, value: data)
        case .empty: self.init(slot: slot, value: nil)
        case .unreadable: return nil
        }
    }
}

extension AutoSwitchWatch {
    private var wait: SlotWait { SlotWait(silence: silence, interval: interval) }

    func getKeychainStanding(of ids: [String]) -> KeychainStanding {
        let now = clock()

        return KeychainStanding(
            isLiveSlotSilent: lastLiveSlot.map { wait.isSilent($0, at: now) } ?? false,
            waitingHats: wait.findWaiting(
                ids,
                slot: Slot.parked,
                at: now
            )
        )
    }

    func askTheSilentKeychainAgain(
        _ hats: Hats,
        since openedAt: Date,
        knowing live: LiveRead?
    ) {
        let now = clock()
        let isSilent = hats.contains { hat in
            if troubles[hat.id] == .credentialUnanswered { return true }
            guard let slot = hat.isWearing ? lastLiveSlot : Slot.parked(hat.id) else { return false }

            return wait.isSilent(slot, at: now)
        }
        guard isSilent else { return }
        poll(
            hats,
            from: .person,
            since: openedAt,
            knowing: live
        )
    }

    static func setTheWait(
        _ wait: SlotWait,
        of world: inout UsageWorld,
        personAskedAt: Date?,
        knowing live: LiveRead?
    ) {
        let now = world.now
        world.mustWait = {
            wait.mustWait(
                $0,
                at: now(),
                since: personAskedAt ?? .distantPast
            )
        }
        guard personAskedAt != nil else { return }
        world.read = createPersonsRead(
            world.read,
            knowing: live,
            silence: wait.silence,
            now: now
        )
    }

    private static func createPersonsRead(
        _ read: @escaping (String) throws -> Data?,
        knowing live: LiveRead?,
        silence: KeychainSilence,
        now: @escaping () -> Date
    ) -> (String) throws -> Data? {
        var known = live
        return { slot in
            let value = try known?.slot == slot ? known?.value : read(slot)
            if known?.slot == slot { known = nil }
            silence.notePersonsRead(of: slot, at: now())

            return value
        }
    }

    static func getLiveCredential(
        after batch: Batch,
        keeping earlier: LiveCredential?,
        polled: Hats
    ) -> LiveCredential? {
        if let read = batch.liveCredential { return read }
        guard let earlier, let worn = polled.first(where: \.isWearing)?.id else { return nil }

        return earlier.hat == worn && batch.troubles[worn] == .credentialUnanswered ? earlier : nil
    }
}
