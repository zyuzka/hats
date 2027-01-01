import Foundation

struct CodexMember: Codable, Equatable {
    let hat: String
    let organization: String?

    init(hat: String, organization: String?) {
        self.hat = hat
        self.organization = organization.flatMap(Account.storableAddress)
    }

    init(_ ticket: CodexTicket) { self.init(hat: ticket.id, organization: ticket.owner.accountID) }
}

struct CodexAllowedPair: Codable, Equatable {
    let one: CodexMember
    let other: CodexMember

    static func of(_ one: CodexMember, _ other: CodexMember) -> CodexAllowedPair? {
        guard one.hat != other.hat, one.organization != nil, other.organization != nil else { return nil }

        return CodexAllowedPair(one: one, other: other)
    }

    func isMade(of first: CodexMember, and second: CodexMember) -> Bool {
        (one == first && other == second) || (one == second && other == first)
    }

    func isOf(_ hat: String) -> Bool { one.hat == hat || other.hat == hat }

    func isOutdated(among members: [CodexMember]) -> Bool {
        [one, other].contains { kept in
            members.contains { $0.hat == kept.hat && $0.organization != nil && $0.organization != kept.organization }
        }
    }
}

enum CodexSwitchScope: Equatable {
    case anyHat
    case inside(CodexAllowedPairs)

    static func of(isGatewayOn: Bool, pairs: CodexAllowedPairs) -> CodexSwitchScope {
        isGatewayOn ? .inside(pairs) : .anyHat
    }

    func allowsGoing(from worn: CodexMember?, to next: CodexMember) -> Bool {
        switch self {
        case .anyHat: return true
        case .inside(let pairs): return pairs.allowsGoing(from: worn, to: next)
        }
    }
}

struct CodexAllowedPairs: Codable, Equatable {
    private(set) var pairs: [CodexAllowedPair] = []

    func allowsGoing(from worn: CodexMember?, to next: CodexMember) -> Bool {
        guard let worn, let mine = worn.organization, let theirs = next.organization else { return false }

        return mine == theirs || pairs.contains { $0.isMade(of: worn, and: next) }
    }

    mutating func allow(_ pair: CodexAllowedPair) {
        pairs.removeAll { $0.isOf(pair.one.hat) && $0.isOf(pair.other.hat) }
        pairs.append(pair)
    }

    mutating func remove(_ pair: CodexAllowedPair) { pairs.removeAll { $0 == pair } }

    mutating func forget(_ hat: String) { pairs.removeAll { $0.isOf(hat) } }

    mutating func dropOutdated(among members: [CodexMember]) {
        pairs.removeAll { $0.isOutdated(among: members) }
    }
}
