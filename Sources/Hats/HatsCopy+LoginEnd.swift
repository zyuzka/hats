import Foundation

extension HatsCopy {
    static func loginEndedAloud(of hat: String) -> String { "\(hat)'s login ended" }

    static func switchedBecauseTheLoginEnded(from hat: String) -> String {
        "\(hat)'s login ended. Log in to \(hat) again before you wear it."
    }

    static func loginEndsSoon(_ end: LoginEnd, now: Date, timeZone: TimeZone = .current) -> (String, String) {
        ("\(end.title)'s login ends soon",
         "It ends \(UsageReading.when(end.endsAt, sameDayAs: now, timeZone: timeZone)). "
            + "Hats cannot renew it, so log in to \(end.title) again.")
    }

    static func loginEnded(
        of hat: String,
        then: AfterTheEnd,
        now: Date,
        timeZone: TimeZone = .current
    ) -> (String, String) {
        let ended = loginEndedAloud(of: hat)
        let body: String
        switch then {
        case .switchIsOff:
            body = "\(ended). Auto-switch is off, so Hats put on no other hat."
        case .nowhereToGo(let by):
            body = getNowhereToGo(
                after: ended,
                strandedBy: by,
                now: now,
                timeZone: timeZone
            )
        case .switchFailed(let next, let reason):
            body = "\(ended), and Hats could not put on \(next): \(reason)"
        case .nextHatWaits(.hatsWaitForARenewedLogin):
            body = "\(ended). The renewed login of another hat is not saved yet. "
                + "Hats puts that hat on as soon as it is saved."
        case .nextHatWaits:
            body = "\(ended). The keychain did not answer, so Hats can't put on another hat yet. "
                + "It will as soon as the keychain answers."
        case .codex:
            body = "\(ended). Hats does not change the Codex hat for this. You can put on another one yourself."
        }

        return ("Log in to \(hat) again", body)
    }
}
