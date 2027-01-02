import Foundation

extension HatsCopy {
    static func getNowhereToGo(
        after reached: String,
        strandedBy: AutoSwitchDeadEnd.StrandedBy,
        now: Date,
        timeZone: TimeZone
    ) -> String {
        let frees = { (at: Date?) in
            freesUp(at, now: now, timeZone: timeZone).map { " \($0), or sooner if you reset a limit." } ?? ""
        }
        switch strandedBy {
        case .noOtherHat:
            return "\(reached). There is no other hat to switch to."
        case .othersNeedSigningIn(let only, let also):
            return "\(reached), and \(signingIn(only, alsoShutOut: also))."
        case .othersAreSpent(let freesUpAt):
            return "\(reached), and no other hat has room." + frees(freesUpAt)
        case .othersAreSpentOrOnVacation(let freesUpAt, let away):
            return "\(reached), and no other hat has room; \(getAlsoOnVacation(away))." + frees(freesUpAt)
        case .othersAreOnVacation(let away):
            return "\(reached), and \(getOthersOnVacation(away))"
        case .othersAreOfAnotherOrganization(let hats):
            return "\(reached). " + getOthersOfAnotherOrganization(hats)
        case .othersHaveNoLimits(let hats, .noOtherHat):
            return "\(reached). " + getOthersWithoutLimits(hats)
        case .othersHaveNoLimits(let hats, let besides):
            let rest = getNowhereToGo(
                after: reached,
                strandedBy: besides,
                now: now,
                timeZone: timeZone
            )
            return "\(rest) " + getOthersWithoutLimits(hats)
        }
    }

    private static func freesUp(_ freesUpAt: Date?, now: Date, timeZone: TimeZone) -> String? {
        guard let freesUpAt, freesUpAt > now else { return nil }

        return "Something frees up \(UsageReading.when(freesUpAt, sameDayAs: now, timeZone: timeZone))"
    }
}
