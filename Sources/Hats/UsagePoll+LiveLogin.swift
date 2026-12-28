import Foundation

extension AutoSwitchWatch {
    static func noteTheLoginNobodyWears(in batch: inout Batch, world: UsageWorld) {
        guard let slot = batch.configuration?.credentialService else { return }
        do {
            batch.noteTheLiveLogin(try world.readForTheUsage(slot, isWearing: true), of: nil)
        } catch {
            batch.liveLogin = nil
        }
    }

    func getHats(namingTheLoginIn batch: inout Batch, among hats: Hats) -> Hats {
        guard !hats.contains(where: \.isWearing), let seen = batch.liveLogin, seen.hat == nil,
              seen.state.isHolding else { return hats }
        let named = getHats(afterReadingTheNameIn: seen.configuration)
        guard let worn = named.first(where: \.isWearing)?.id else { return hats }
        batch.liveLogin?.hat = worn
        batch.troubles.removeValue(forKey: worn)
        batch.refusedWhileParked.remove(worn)

        return named
    }
}

extension UsagePollBatch {
    mutating func noteTheLiveLogin(_ live: Data?, of hat: String?) {
        guard let configuration else { return }
        liveLogin = LiveLoginSighting(
            hat: hat,
            configuration: configuration,
            state: .of(live)
        )
    }
}
