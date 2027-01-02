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
        let unwritten = renewals.findUnwrittenSlots()

        return KeychainStanding(
            isLiveSlotSilent: lastLiveSlot.map { wait.isSilent($0, at: now) } ?? false,
            waitingHats: wait.findWaiting(
                ids,
                slot: Slot.parked,
                at: now
            ),
            hatsWithAnUnstoredLogin: Set(ids.filter { unwritten.contains(Slot.parked($0)) })
        )
    }

    func askTheSilentKeychainAgain(
        _ hats: Hats,
        since openedAt: Date,
        knowing live: LiveRead?
    ) {
        let now = clock()
        let waiting = wait.findWaiting(
            hats.map(\.id),
            slot: Slot.parked,
            at: now
        )
        let isSilent = !waiting.isEmpty || hats.contains { hat in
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
            silence: wait.silence,
            now: now
        )
        world.knownLive = live
        if let live { wait.silence.notePersonsRead(of: live.slot, at: now()) }
    }

    static func askTheParkedSlotOfTheWornHat(
        in hats: Hats,
        world: UsageWorld,
        wait: SlotWait
    ) {
        guard let worn = hats.first(where: \.isWearing)?.id else { return }
        let slot = Slot.parked(worn)
        let isWaiting = wait.mustWait(
            slot,
            at: world.now(),
            since: .distantPast
        )
        guard isWaiting, !world.mustWait(slot) else { return }
        _ = try? world.read(slot)
    }

    private static func createPersonsRead(
        _ read: @escaping (String) throws -> Data?,
        silence: KeychainSilence,
        now: @escaping () -> Date
    ) -> (String) throws -> Data? {
        { slot in
            let value = try read(slot)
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
