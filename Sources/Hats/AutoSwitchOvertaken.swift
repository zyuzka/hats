import Foundation

struct AutoSwitchOvertaken: LocalizedError {
    var errorDescription: String? { "the auto-switch settings changed while Hats checked the logins" }

    static func requireStillWanted(
        _ decidedBy: AutoSwitchPolicy,
        now: AutoSwitchPolicy,
        target: Account?
    ) throws {
        guard now == decidedBy, target?.vacationSince == nil else { throw AutoSwitchOvertaken() }
    }
}
