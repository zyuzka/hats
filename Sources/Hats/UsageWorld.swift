import Foundation

struct SlotStillWaiting: Error {}

struct UsageWorld {
    var liveSlot: () -> String?
    var read: (String) throws -> Data?
    var write: (String, Data) throws -> Void
    var renew: (String, [String]) -> Renewal
    var usage: (String) -> UsageFetch
    var now: () -> Date
    var log: (String, [String: String]) -> Void
    var mayAsk: (String, SeenLogin) -> Bool = { _, _ in true }
    var mustWait: (String) -> Bool

    static func real(keychain: KeychainWorld) -> UsageWorld {
        UsageWorld(
            liveSlot: { (try? CLIState.configurationRemembered(world: .real))?.credentialService },
            read: keychain.read,
            write: keychain.write,
            renew: { TokenRenewal.renew(refreshToken: $0, scopes: $1) },
            usage: { UsageFetcher.fetch(token: $0) },
            now: Date.init,
            log: { Journal.log($0, $1) },
            mustWait: {
                SlotWait(silence: .shared, interval: SlotWait.usualInterval).mustWait(
                    $0,
                    at: Date(),
                    since: .distantPast
                )
            }
        )
    }

    func readUnlessWaiting(_ slot: String) throws -> Data? {
        guard !mustWait(slot) else { throw SlotStillWaiting() }

        return try read(slot)
    }
}
