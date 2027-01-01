import Foundation

struct CodexNamed: Equatable {
    let member: CodexMember
    let title: String

    init(_ ticket: CodexTicket) { (member, title) = (CodexMember(ticket), ticket.title) }

    init(_ row: HatRowState) {
        (member, title) = (CodexMember(hat: row.id, organization: row.codexOrganization), row.title)
    }
}

extension [CodexNamed] {
    func getTitle(of id: String) -> String? {
        guard let named = first(where: { $0.member.hat == id }) else { return nil }
        guard contains(where: { $0.member.hat != id && $0.title == named.title }) else { return named.title }
        let number = named.member.organization.map(JournalPrivacy.getShortNumber) ?? "unknown"

        return "\(named.title) (organization \(number))"
    }
}
