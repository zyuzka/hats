import Foundation

extension HatsCopy {
    static func keptOnForItsOwner(_ found: LoginOfAnotherOwner) -> String {
        "the login in use is of another \(found.isOfAnotherAccount ? "account" : "organization") than the stored one, "
            + "so this hat stays on; when you put on another hat, Hats asks whether to replace the stored login, "
            + "and Cancel leaves this hat on"
    }

    static func replacingTheLogin(_ found: LoginOfAnotherOwner) -> HatPrompt {
        let (old, new) = getNames(of: found)

        return HatPrompt(
            title: "Replace the login of \(old) with the login of \(new)?",
            text: "Hats deletes the stored login of \(old) (\(found.address)). "
                + "To get it back, you must log in to it again.",
            buttons: ["Replace", "Cancel"]
        )
    }

    private static func getNames(of found: LoginOfAnotherOwner) -> (String, String) {
        let (stored, live) = (found.stored, found.live)
        guard !found.isOfAnotherAccount else {
            return (getAccountName(of: stored), getAccountName(of: live))
        }
        let isOneName = stored.organization == live.organization

        return (
            getOrganizationName(of: stored, withTheNumber: isOneName),
            getOrganizationName(of: live, withTheNumber: isOneName)
        )
    }

    private static func getAccountName(of named: NamedOwner) -> String {
        let account = "account \(JournalPrivacy.getShortNumber(named.owner.accountUUID))"

        return named.organization.map { "\(account) in \($0)" } ?? account
    }

    private static func getOrganizationName(of named: NamedOwner, withTheNumber isNumbered: Bool) -> String {
        let number = named.owner.organizationUUID.map(JournalPrivacy.getShortNumber) ?? "-"
        guard let name = named.organization else { return "organization \(number)" }

        return isNumbered ? "\(name) (\(number))" : name
    }
}
