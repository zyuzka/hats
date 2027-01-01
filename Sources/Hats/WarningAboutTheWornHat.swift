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
        guard isOn || warning?.isAboutAnEndedLogin == true,
              hasOnlyHatsThatAreStillHere(warning, among: rows(of: tool)) else { return nil }
        return warning
    }

    var showsAWarningAboutTheWornHat: Bool { warningAboutTheWornHat != nil }

    func deadEndBanner(on tool: Tool = .claudeCode, now: Date, timeZone: TimeZone = .current) -> DeadEndBanner? {
        let warning = warningAboutTheWornHat(on: tool)
        if case .loginEnded(let login, _) = warning, let text = warning?.text(
            hat: login.title,
            now: now,
            timeZone: timeZone
        ) {
            return DeadEndBanner(line: text.1, signInTo: findHatToSignInAgain(login, on: tool))
        }
        guard case .nowhereToGoAtALimit(let limit, let by) = warning else { return nil }
        let line = HatsCopy.nowhereToGo(
            of: wearing(on: tool)?.title ?? "This hat",
            limit: limit,
            strandedBy: by,
            now: now,
            timeZone: timeZone
        ).1

        return DeadEndBanner(line: line, signInTo: theOneHatToSignInTo(by, on: tool))
    }

    func hasOnlyHatsThatAreStillHere(_ warning: AutoSwitchWarning?) -> Bool {
        hasOnlyHatsThatAreStillHere(warning, among: rows)
    }

    func hasOnlyHatsThatAreStillHere(_ warning: AutoSwitchWarning?, among rows: [HatRowState]) -> Bool {
        var ended: String?
        if case .loginEnded(let login, _) = warning { ended = login.hat }
        guard ended == nil || rows.contains(where: { $0.id == ended }) else { return false }
        let withoutLimits = warning?.strandedBy?.hatsWithoutLimits.map(\.id) ?? []
        let ofAnotherOrganization = warning?.strandedBy?.hatsOfAnotherOrganization.map(\.id) ?? []
        guard (withoutLimits + ofAnotherOrganization).allSatisfy({ named in
            rows.contains { $0.id == named && !$0.isSkippedByTheSwitch }
        }) else { return false }
        if let warning, let away = findHatsNamedOnVacation(in: warning) {
            return Set(away.map(\.id)) == Set(rows.filter { $0.isSkippedByTheSwitch && $0.id != ended }.map(\.id))
        }
        let others = warning?.strandedBy?.withoutThoseWithNoLimits
        guard case .othersNeedSigningIn(let first, let also) = others else { return true }

        return ([first] + also).allSatisfy { named in
            rows.contains { $0.id == named.id && !$0.isSkippedByTheSwitch }
        }
    }

    private func findHatsNamedOnVacation(in warning: AutoSwitchWarning) -> [HatOnVacation]? {
        switch warning {
        case .unreadableAndOthersAreOnVacation(let away),
             .everyOtherHatIsSpentOrOnVacation(let away):
            return away
        case .nowhereToGoAtALimit, .unreadableAndStranded, .loginEnded:
            return warning.strandedBy?.hatsOnVacation
        case .willSwitchWhenItCan,
             .hatsWaitForTheKeychain,
             .hatsWaitForARenewedLogin,
             .nowhereFreshToGo,
             .unreadableAndPutOnByHand,
             .everyOtherHatIsSpent:
            return nil
        }
    }

    private func findHatToSignInAgain(_ login: EndedLogin, on tool: Tool) -> ShutOutHat? {
        rows(of: tool).first { $0.id == login.hat }.map {
            ShutOutHat(id: $0.id, title: $0.title, blocker: $0.blocker ?? "", loginAction: $0.loginAction)
        }
    }

    private func theOneHatToSignInTo(_ by: AutoSwitchDeadEnd.StrandedBy, on tool: Tool) -> ShutOutHat? {
        guard case .othersNeedSigningIn(let only, let also) = by.withoutThoseWithNoLimits,
              also.isEmpty,
              !rows(of: tool).contains(where: { $0.id == only.id && $0.blocker == nil && $0.largeLogin != nil }) else { return nil }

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
