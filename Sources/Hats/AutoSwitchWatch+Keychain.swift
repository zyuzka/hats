import Foundation

extension AutoSwitchWatch {
    func getKeychainStanding(of ids: [String]) -> KeychainStanding {
        let wait = SlotWait(silence: silence, interval: interval)
        let now = clock()
        let waiting = ids.filter {
            wait.mustWait(
                Slot.parked($0),
                at: now,
                since: .distantPast
            )
        }

        return KeychainStanding(
            isLiveSlotSilent: lastLiveSlot.map { wait.isSilent($0, at: now) } ?? false,
            waitingHats: Set(waiting)
        )
    }

    func askTheSilentKeychainAgain(_ hats: Hats) {
        guard hats.contains(where: { troubles[$0.id] == .credentialUnanswered }) else { return }
        poll(hats, from: .person)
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
