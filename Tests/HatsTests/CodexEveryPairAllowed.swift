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
            allowed: .every(among: all.map(CodexMember.init)),
            forThePoll: .inside(.every(among: all.map(CodexMember.init)))
        )
    }
}

extension CodexAutoSwitch {
    static func world(of rows: [HatRowState], keychain: KeychainStanding, at now: Date) -> AutoSwitchWorld {
        world(of: rows, keychain: keychain, allowed: .inside(.every(among: rows)), at: now)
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
            allowed: .inside(.every(among: rows)),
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
            allowed: .inside(.every(among: rows)),
            at: now
        )
    }

    static func nextHat(
        policy: AutoSwitchPolicy,
        rows: [HatRowState],
        keychain: KeychainStanding,
        at now: Date
    ) -> String? {
        nextHat(policy: policy, rows: rows, keychain: keychain, allowed: .inside(.every(among: rows)), at: now)
    }
}

extension CodexDesk {
    func wear(
        _ target: CodexTicket,
        among hats: [CodexTicket],
        over expected: CodexOwner?,
        written: ((CodexWorn) -> Void)? = nil,
        then: @escaping (Result<CodexWorn, Error>, [CodexRenewed]) -> Void
    ) {
        wear(target, among: hats, over: expected, mayLeave: { _ in true }, written: written, then: then)
    }

    func wearNow(
        _ target: CodexTicket,
        among hats: [CodexTicket],
        needsALiveLogin: Bool,
        hush: CodexWriteJob?
    ) throws -> CodexWorn {
        try wearNow(
            target,
            among: hats,
            over: nil,
            mayLeave: { _ in true },
            needsALiveLogin: needsALiveLogin,
            hush: hush
        )
    }
}

extension CodexAutoPick {
    init(target: CodexTicket, insteadOf: String, among: [CodexTicket]) {
        self.init(target: target, insteadOf: insteadOf, among: among, mayLeave: { _ in true })
    }
}
