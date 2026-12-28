import Foundation

extension HatsCopy {
    static let theLoginEndedAloud = "its login ended"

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
        strandedBy by: AutoSwitchDeadEnd.StrandedBy?,
        now: Date,
        timeZone: TimeZone = .current
    ) -> (String, String) {
        let title = "Log in to \(hat) again"
        guard let by else {
            return (title, "\(hat)'s login ended. Auto-switch is off, so Hats put on no other hat.")
        }

        return (title, getNowhereToGo(
            after: "\(hat)'s login ended",
            strandedBy: by,
            now: now,
            timeZone: timeZone
        ))
    }
}
