import Foundation

extension AutoSwitchWatch {
    static func noteTheRememberedLogin(of hats: Hats, in batch: inout Batch, world: UsageWorld) {
        guard !hats.contains(where: \.isWearing), let configuration = batch.configuration,
              let remembered = world.remembered, remembered.isIn(configuration),
              hats.contains(where: { $0.id == remembered.hat }) else { return }
        let slot = configuration.credentialService
        batch.liveSlot = slot
        do {
            batch.noteTheLiveLogin(
                try world.readForTheUsage(slot, isWearing: true),
                of: nil,
                at: world.now()
            )
        } catch {
            batch.liveLogin = nil
        }
    }
}

extension UsagePollBatch {
    mutating func noteTheLiveLogin(_ live: Data?, of hat: String?, at moment: Date) {
        guard let configuration else { return }
        liveLogin = LiveLoginSighting(
            hat: hat,
            configuration: configuration,
            state: .of(live),
            readAt: moment
        )
    }
}
