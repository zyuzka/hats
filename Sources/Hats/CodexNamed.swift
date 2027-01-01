import Foundation

struct CodexNamed: Equatable {
    let member: CodexMember
    let title: String

    init(_ ticket: CodexTicket) { (member, title) = (CodexMember(ticket), ticket.title) }

    init(_ row: HatRowState) {
        (member, title) = (CodexMember(hat: row.id, organization: row.codexOrganization), row.title)
    }

    var shownOrganization: String {
        "organization \(member.organization.map(JournalPrivacy.getShortNumber) ?? "unknown")"
    }
}

extension [CodexNamed] {
    func getTitle(of id: String) -> String? {
        guard let named = first(where: { $0.member.hat == id }) else { return nil }
        let namesakes = filter { $0.member.hat != id && $0.title == named.title }
        guard !namesakes.isEmpty else { return named.title }
        let organization = named.shownOrganization
        guard namesakes.contains(where: { $0.shownOrganization == organization }) else {
            return "\(named.title) (\(organization))"
        }

        return "\(named.title) (\(organization), hat \(JournalPrivacy.getShortNumber(id)))"
    }
}
