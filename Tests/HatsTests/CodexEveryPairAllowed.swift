import Foundation
@testable import Hats

extension CodexAllowedPairs {
    static func every(among members: [CodexMember]) -> CodexAllowedPairs {
        var allowed = CodexAllowedPairs()
        for (index, one) in members.enumerated() {
            for other in members[(index + 1)...] { CodexAllowedPair.of(one, other).map { allowed.allow($0) } }
        }

        return allowed
    }

    static func every(among rows: [HatRowState]) -> CodexAllowedPairs {
        every(among: rows.map { CodexMember(hat: $0.id, organization: $0.codexOrganization) })
    }
}

extension CodexGatewayHats {
    init(all: [CodexTicket], candidates: [CodexTicket], withoutLimits: [HatWithoutLimits] = []) {
        self.init(
            all: all,
            candidates: candidates,
            withoutLimits: withoutLimits,
            allowed: .every(among: all.map(CodexMember.init))
        )
    }
}

extension CodexAutoSwitch {
    static func world(of rows: [HatRowState], keychain: KeychainStanding, at now: Date) -> AutoSwitchWorld {
        world(of: rows, keychain: keychain, allowed: .every(among: rows), at: now)
    }

    static func outcome(
        policy: AutoSwitchPolicy,
        rows: [HatRowState],
        keychain: KeychainStanding,
        handWorn: HandWornHat?,
        at now: Date
    ) -> AutoSwitchOutcome {
        outcome(
            policy: policy,
            rows: rows,
            keychain: keychain,
            handWorn: handWorn,
            allowed: .every(among: rows),
            at: now
        )
    }

    static func reasonForHolding(
        policy: AutoSwitchPolicy,
        rows: [HatRowState],
        keychain: KeychainStanding,
        handWorn: HandWornHat?,
        at now: Date
    ) -> AutoSwitchHold? {
        reasonForHolding(
            policy: policy,
            rows: rows,
            keychain: keychain,
            handWorn: handWorn,
            allowed: .every(among: rows),
            at: now
        )
    }

    static func nextHat(
        policy: AutoSwitchPolicy,
        rows: [HatRowState],
        keychain: KeychainStanding,
        at now: Date
    ) -> String? {
        nextHat(policy: policy, rows: rows, keychain: keychain, allowed: .every(among: rows), at: now)
    }
}
