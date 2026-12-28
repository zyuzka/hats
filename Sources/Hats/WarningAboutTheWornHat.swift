import Foundation

struct DeadEndBanner: Equatable {
    let line: String
    let signInTo: ShutOutHat?
}

extension HatsSnapshot {
    var warningAboutTheWornHat: AutoSwitchWarning? { warningAboutTheWornHat(on: .claudeCode) }

    func warningAboutTheWornHat(on tool: Tool) -> AutoSwitchWarning? {
        let (isOn, warning) = tool == .codex
            ? (settings.codexAutoSwitch.isOn, codexAutoSwitchWarning)
            : (settings.autoSwitch.isOn, autoSwitchWarning)
        guard isOn, hasOnlyHatsThatAreStillHere(warning, among: rows(of: tool)) else { return nil }
        return warning
    }

    var showsAWarningAboutTheWornHat: Bool { warningAboutTheWornHat != nil }

    func deadEndBanner(on tool: Tool = .claudeCode, now: Date, timeZone: TimeZone = .current) -> DeadEndBanner? {
        guard case .nowhereToGoAtALimit(let limit, let by) = warningAboutTheWornHat(on: tool) else {
            return nil
        }
        let line = HatsCopy.nowhereToGo(
            of: wearing(on: tool)?.title ?? "This hat",
            limit: limit,
            strandedBy: by,
            now: now,
            timeZone: timeZone
        ).1

        return DeadEndBanner(line: line, signInTo: theOneHatToSignInTo(by))
    }

    func hasOnlyHatsThatAreStillHere(_ warning: AutoSwitchWarning?) -> Bool {
        hasOnlyHatsThatAreStillHere(warning, among: rows)
    }

    func hasOnlyHatsThatAreStillHere(_ warning: AutoSwitchWarning?, among rows: [HatRowState]) -> Bool {
        if let warning, let away = findHatsNamedOnVacation(in: warning) {
            return Set(away.map(\.id)) == Set(rows.filter(\.isSkippedByTheSwitch).map(\.id))
        }
        let shutOut: (ShutOutHat, [ShutOutHat])
        switch warning {
        case .nowhereToGoAtALimit(_, .othersNeedSigningIn(let first, let also)),
             .unreadableAndStranded(.othersNeedSigningIn(let first, let also)):
            shutOut = (first, also)
        default:
            return true
        }
        let (first, also) = shutOut

        return ([first] + also).allSatisfy { named in
            rows.contains { $0.id == named.id && !$0.isSkippedByTheSwitch }
        }
    }

    private func findHatsNamedOnVacation(in warning: AutoSwitchWarning) -> [HatOnVacation]? {
        switch warning {
        case .unreadableAndOthersAreOnVacation(let away),
             .everyOtherHatIsSpentOrOnVacation(let away),
             .nowhereToGoAtALimit(_, .othersAreOnVacation(let away)),
             .nowhereToGoAtALimit(_, .othersAreSpentOrOnVacation(_, let away)),
             .unreadableAndStranded(.othersAreOnVacation(let away)),
             .unreadableAndStranded(.othersAreSpentOrOnVacation(_, let away)):
            return away
        case .willSwitchWhenItCan,
             .hatsWaitForTheKeychain,
             .hatsWaitForARenewedLogin,
             .nowhereFreshToGo,
             .everyOtherHatIsSpent,
             .nowhereToGoAtALimit(_, .noOtherHat),
             .nowhereToGoAtALimit(_, .othersNeedSigningIn),
             .nowhereToGoAtALimit(_, .othersAreSpent),
             .unreadableAndStranded(.noOtherHat),
             .unreadableAndStranded(.othersNeedSigningIn),
             .unreadableAndStranded(.othersAreSpent):
            return nil
        }
    }

    private func theOneHatToSignInTo(_ by: AutoSwitchDeadEnd.StrandedBy) -> ShutOutHat? {
        guard case .othersNeedSigningIn(let only, let also) = by, also.isEmpty else { return nil }

        return only
    }
}

extension AppDelegate {
    func whatTheWearTakesAway() -> WhatTheWearTookAway {
        let taken = WhatTheWearTookAway(
            warning: lastAutoSwitchWarning,
            announced: lastAnnouncedWarning,
            pollsLanded: pollsLanded,
            wearing: liveIdentity.email
        )
        lastAutoSwitchWarning = nil
        lastAnnouncedWarning = nil

        return taken
    }

    func putBackWhatTheWearTookAway(_ taken: WhatTheWearTookAway) {
        guard taken.isStillTheWorldToPutBack(pollsLanded: pollsLanded, wearing: liveIdentity.email)
        else { return }
        lastAutoSwitchWarning = taken.warning
        lastAnnouncedWarning = taken.announced
    }
}
