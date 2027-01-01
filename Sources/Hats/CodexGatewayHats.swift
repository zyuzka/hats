import Foundation

struct CodexGatewayHats: Equatable {
    var all: [CodexTicket] = []
    var candidates: [CodexTicket] = []
    var withoutLimits: [HatWithoutLimits] = []
    var allowed: CodexAllowedPairs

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

    private func isAllowed(_ hat: CodexTicket, after wearing: String) -> Bool {
        allowed.allowsGoing(from: all.first { $0.id == wearing }.map(CodexMember.init), to: CodexMember(hat))
    }

    private func canPutOn(_ hat: CodexTicket) -> Bool {
        !hat.needsSignIn && !withoutLimits.contains { $0.id == hat.id }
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
