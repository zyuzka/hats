import Foundation

extension AutoSwitchWatch {
    static func noteTheLoginNobodyWears(in batch: inout Batch, world: UsageWorld) {
        guard let slot = batch.configuration?.credentialService else { return }
        let live: Data?
        do {
            live = try world.readForTheUsage(slot, isWearing: true)
        } catch {
            return
        }
        batch.liveLogin = LiveLoginSighting(
            hat: nil,
            slot: slot,
            state: .of(live, at: world.now())
        )
    }

    static func noteTheLiveLogin(
        _ live: Data?,
        in slot: String,
        of hat: (id: String, isWearing: Bool),
        in batch: inout Batch,
        world: UsageWorld
    ) {
        guard hat.isWearing else { return }
        batch.liveLogin = LiveLoginSighting(
            hat: hat.id,
            slot: slot,
            state: .of(live, at: world.now())
        )
    }
}
