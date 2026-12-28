import Foundation

extension AutoSwitchWatch {
    static func noteTheRememberedLogin(of hats: Hats, in batch: inout Batch, world: UsageWorld) {
        guard !hats.contains(where: \.isWearing), let configuration = batch.configuration else { return }
        let isRemembered = world.remembered?.isIn(configuration) == true
            && hats.contains { $0.id == world.remembered?.hat }
        let isUnnamed = world.unnamed?.hasTheSettings(of: configuration) == true
        guard isRemembered || (isUnnamed && !hats.isEmpty) else { return }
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
    var holdsAToken: Bool { liveLogin?.state.isHolding == true }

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
