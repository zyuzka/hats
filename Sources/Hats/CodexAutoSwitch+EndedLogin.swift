import Foundation

extension CodexAutoSwitch {
    static func findEndedLogin(in rows: [HatRowState], book: CodexUsageBook) -> EndedLogin? {
        guard let worn = rows.first(where: \.isWearing), book.hasTheLoginEnded(of: worn.id) else { return nil }

        return EndedLogin(hat: worn.id, title: worn.title)
    }

    static func isStillEnded(_ live: Data, of hat: String, in book: CodexUsageBook, at now: Date) -> Bool {
        let step = CodexUsageStep.of(live, at: now)
        if book.troubles[hat] == .needsLogin { return step == .trouble(.needsLogin) }
        guard let refused = book.refusals[hat], refused.isAnEnd else { return false }

        return step.getLogin(isWorn: true)?.fingerprint == refused.fingerprint
    }
}

struct CodexRefusals: Equatable {
    static let beforeAnEnd = 2

    let fingerprint: String
    var count = 1

    var isAnEnd: Bool { count >= Self.beforeAnEnd }
}

extension CodexUsageBook {
    func hasTheLoginEnded(of id: String) -> Bool {
        troubles[id] == .needsLogin || refusals[id]?.isAnEnd == true
    }

    func getRefusals(of id: String, after trouble: CodexUsageTrouble) -> CodexRefusals? {
        let earlier = refusals[id]
        guard trouble == .loginRefused, let login = logins.getLogin(of: id) else {
            return earlier?.isAnEnd == true ? earlier : nil
        }
        guard var next = earlier, next.fingerprint == login.fingerprint else {
            return CodexRefusals(fingerprint: login.fingerprint)
        }
        next.count += 1

        return next
    }
}
