import Foundation

struct UsageWorld {
    var configuration: () -> CLIConfiguration?
    var sessionSlots: () -> [String]?
    var read: (String) throws -> Data?
    var write: (String, Data) throws -> Void
    var renew: (String, [String]) -> Renewal
    var usage: (String) -> UsageFetch
    var profile: (String) -> ProfileFetch
    var now: () -> Date
    var log: (String, [String: String]) -> Void
    var mayAsk: (String, SeenLogin) -> Bool = { _, _ in true }
    var mustWait: (String) -> Bool
    var measure: (_ liveSlot: String, _ login: Data) -> LoginSize
    var knownLive: LiveRead?
    var remembered: WornLogin?
    var memory = LoginMemory()
    var renewals = HeldRenewals()

    var writer: RenewalWriter {
        RenewalWriter(
            sessionSlots: sessionSlots,
            read: read,
            write: write,
            mustWait: mustWait,
            log: log
        )
    }

    static func real(keychain: KeychainWorld, system: SystemWorld = .real) -> UsageWorld {
        UsageWorld(
            configuration: { try? CLIState.configurationRemembered(world: system) },
            sessionSlots: { CLIState.findCredentialServices(world: system) },
            read: keychain.read,
            write: keychain.write,
            renew: { TokenRenewal.renew(refreshToken: $0, scopes: $1) },
            usage: { UsageFetcher.fetch(token: $0) },
            profile: { ProfileFetcher.fetch(token: $0) },
            now: Date.init,
            log: { Journal.log($0, $1) },
            mustWait: { keychain.mustWait($0, at: Date()) },
            measure: keychain.measure
        )
    }

    func readForTheUsage(_ slot: String, isWearing: Bool) throws -> Data? {
        if isWearing, let knownLive, knownLive.slot == slot { return knownLive.value }

        return try readUnlessWaiting(slot)
    }

    func readUnlessWaiting(_ slot: String) throws -> Data? {
        guard !mustWait(slot) else { throw SlotStillWaiting() }

        return try read(slot)
    }
}
