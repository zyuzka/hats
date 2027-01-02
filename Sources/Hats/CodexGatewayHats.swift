import Foundation

struct CodexGatewayHats: Equatable {
    var all: [CodexTicket] = []
    var candidates: [CodexTicket] = []
    var withoutLimits: [HatWithoutLimits] = []
    var allowed: CodexAllowedPairs
    var forThePoll: CodexSwitchScope

    static func findCandidates(
        in hats: [Account],
        worn: String?,
        usage: CodexUsageBook,
        ticket: (Account) -> CodexTicket?
    ) -> [CodexTicket] {
        hats.filter { $0.vacationSince == nil }
            .map { usage.getHatWithItsDeadLogin($0, worn: worn) }
            .compactMap(ticket)
    }

    static func findWithoutLimits(among candidates: [CodexTicket], usage: CodexUsageBook) -> [HatWithoutLimits] {
        candidates.filter { usage.hasNoLimits($0.id) }.map {
            HatWithoutLimits(id: $0.id, title: $0.title, needsSignIn: $0.needsSignIn)
        }
    }

    func next(after hatID: String, skipping tried: Set<String>) -> [CodexTicket] {
        let start = (candidates.firstIndex { $0.id == hatID }).map { $0 + 1 } ?? 0
        let ordered = Array(candidates[start...]) + Array(candidates[..<start])
        return ordered.filter {
            !tried.contains($0.id) && $0.id != hatID && canPutOn($0) && isAllowed($0, after: hatID)
        }
    }

    func hasEveryoneRefused(_ tried: Set<String>, wearing: String) -> Bool {
        candidates.filter { canPutOn($0) && isAllowed($0, after: wearing) }.allSatisfy { tried.contains($0.id) }
    }

    func findNotAllowed(_ tried: Set<String>, wearing: String) -> [CodexTicket] {
        candidates.filter {
            !tried.contains($0.id) && $0.id != wearing && canPutOn($0) && !isAllowed($0, after: wearing)
        }
    }

    func findPassedOver(_ tried: Set<String>) -> [HatWithoutLimits] {
        withoutLimits.filter { !tried.contains($0.id) }
    }

    func allowsGoing(from owner: CodexOwner?, to next: CodexTicket, in scope: CodexSwitchScope) -> Bool {
        scope.allowsGoing(from: all.first { $0.owner == owner }.map(CodexMember.init), to: CodexMember(next))
    }

    func hasStill(_ hat: CodexTicket) -> Bool { all.contains { $0.id == hat.id && $0.owner == hat.owner } }

    private func isAllowed(_ hat: CodexTicket, after wearing: String) -> Bool {
        allowsGoing(from: all.first { $0.id == wearing }?.owner, to: hat, in: .inside(allowed))
    }

    private func canPutOn(_ hat: CodexTicket) -> Bool {
        !hat.needsSignIn && !withoutLimits.contains { $0.id == hat.id }
    }
}

extension CodexGatewayDesk {
    func createLeaveCheck(to target: CodexTicket, when isAllowed: @escaping CodexLeaveCheck) -> CodexLeaveCheck {
        { [weak self] owner in self?.hats.hasStill(target) == true && isAllowed(owner) }
    }

    func createPairsCheck(to target: CodexTicket) -> CodexLeaveCheck {
        createLeaveCheck(to: target) { [weak self] owner in
            guard let hats = self?.hats else { return false }

            return hats.allowsGoing(from: owner, to: target, in: .inside(hats.allowed))
        }
    }

    func createPollCheck(to target: CodexTicket) -> CodexLeaveCheck {
        createLeaveCheck(to: target) { [weak self] owner in
            guard let hats = self?.hats else { return false }

            return hats.allowsGoing(from: owner, to: target, in: hats.forThePoll)
        }
    }
}

enum CodexGatewayWanted {
    static func isWanted(hasCodexHats: Bool, enabled: Bool?) -> Bool {
        hasCodexHats && (enabled ?? true)
    }
}

struct CodexGatewayInputs: Equatable {
    let hats: CodexGatewayHats
    let wanted: Bool
    let port: Int
    let secret: String?
}
