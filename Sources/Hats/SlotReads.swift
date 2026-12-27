import Foundation

struct SlotStillWaiting: Error {}

final class SlotReads {
    private let read: (String) throws -> Data?
    private let mustWait: (String) -> Bool
    private(set) var answered: Set<String> = []
    private(set) var unanswered: Set<String> = []

    init(world: UsageWorld) {
        read = world.read
        mustWait = world.mustWait
    }

    func getValue(in slot: String) throws -> Data? {
        guard !mustWait(slot), !unanswered.contains(slot) else { throw SlotStillWaiting() }
        do {
            let value = try read(slot)
            answered.insert(slot)
            return value
        } catch let silence as KeychainUnanswered {
            answered.remove(slot)
            unanswered.insert(slot)
            throw silence
        } catch {
            answered.insert(slot)
            throw error
        }
    }
}

struct SlotWait: Equatable {
    static let fewestPolls = 2

    private var backoff = RenewalBackoff()

    var isAnySlotSilent: Bool { backoff.hasFailures }

    func isSilent(_ slot: String?) -> Bool { slot.map(backoff.hasFailed) ?? false }

    func mustWait(_ slot: String, at now: Date) -> Bool { !backoff.allows(slot, at: now) }

    mutating func note(_ batch: UsagePollBatch, every interval: TimeInterval, at now: Date) {
        for slot in batch.answeredSlots { backoff.succeeded(slot) }
        for slot in batch.unansweredSlots {
            noteSilence(of: slot, isLive: slot == batch.liveSlot, every: interval, at: now)
        }
    }

    mutating func noteSilence(of slot: String, isLive: Bool, every interval: TimeInterval, at now: Date) {
        backoff.failed(
            slot,
            at: now,
            pollingEvery: interval,
            isWorn: isLive,
            waitingAtLeast: Self.fewestPolls
        )
    }

    mutating func keep(_ ids: Set<String>, liveSlot: String?) {
        backoff.keep(Set(ids.map(Slot.parked)).union([liveSlot].compactMap { $0 }))
    }
}
