import Foundation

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

    func askTheSilentKeychainAgain(_ hats: Hats) {
        let now = clock()
        let isSilent = hats.contains { hat in
            if troubles[hat.id] == .credentialUnanswered { return true }
            guard let slot = hat.isWearing ? lastLiveSlot : Slot.parked(hat.id) else { return false }

            return wait.isSilent(slot, at: now)
        }
        if isSilent { poll(hats, from: .person) }
    }

    static func createPersonsRead(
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
