import Foundation

extension HatsCopy {
    static let contextHeading = "When the context window fills up"
    static let contextAdvanced = "background work, Codex, how long notes are kept"
    static let warnAt = "Warn at"
    static let anchorAt = "Save a resume note at"
    static let afterAnchoring = "Then"
    static let contextThresholdsNote =
        "Needs the session handoff plugin, with mods on in Claude Code 2.1.323 or later. A session is told "
            + "once per threshold, again after its context gets smaller; an idle session hears of it with its "
            + "next message. A session already past the lower threshold at its first answer gets neither."
    static let drainBackgroundWork = "Drain background work"
    static let autoCompactWindowScope =
        "Hats reads its own environment, the managed settings and the user settings.json, not a project's "
            + ".claude/settings*.json; the plugin checks each running session. Codex is not affected."

    static func getAutoCompactWindowWarning(_ check: AutoCompactWindowCheck?) -> String? {
        switch check {
        case .none, .enough:
            return nil
        case .small(let models):
            let isNamed = !models.isEmpty
            let named = isNamed ? " for " + models.joined(separator: ", ") : ""
            let sessions = isNamed ? "sessions on it" : "Claude sessions"
            let place = isNamed ? "in a session on each model named here" : "in Claude Code"
            return "The compaction window of Claude Code is under 1,000,000 or not set\(named). Claude Code then "
                + "compacts a session before these thresholds (by default at about 367k tokens), and \(sessions) "
                + "skip them. Type /autocompact 1000000 \(place) to compact at about 967k; it does not help when "
                + "managed settings hold a smaller window. " + autoCompactWindowScope
        case .unreadable(let file, let reason):
            return "Hats could not read \(file): \(reason), so it does not know the compaction window of Claude "
                + "Code. If that window is under 1,000,000, Claude sessions skip these thresholds; "
                + "/autocompact 1000000 in Claude Code fixes it. " + autoCompactWindowScope
        }
    }

    static let continueCodex = "Continue Codex sessions after compaction"
    static let continueCodexNeedsThresholds = "Needs both “Warn at” and “Save a resume note at” turned on."
    static let continueCodexNote =
        "A Codex window in the shared service that ends a turn past the anchor threshold, has a resume note "
            + "written since its last compaction and stays idle for 20 seconds is compacted by Hats, which then "
            + "starts a turn that tells it to continue the work you asked for, with the resume note as data. "
            + "That turn shows in the window as if you typed it. A turn you start at that very moment can be cut off."
    static let drainShort = "After a warning, no new background work starts, and saving waits for what runs."
    static let drainNote =
        "From a context or hat-limit warning on, new subagents, workflows, monitors and background commands "
            + "are refused. Not refused: a command Claude Code moves to the background itself, after its time "
            + "limit, and a skill that runs in the background — both are waited for; a command detached with & or "
            + "nohup is neither waited for nor listed. At the anchor threshold the session waits for running work "
            + "up to this long, then anchors and lists what still runs. A monitor on a socket and a teammate are "
            + "listed, not waited for. Scheduled wake-ups are not refused."

    static func getAfterSaveTitle(_ action: AfterSave) -> String {
        switch action {
        case .tell:
            return "Only tell me"
        case .offerClear:
            return "Tell me and offer /clear"
        case .offerExit:
            return "Tell me and offer /exit and a new session"
        case .clear:
            return "Clear and go on from the note"
        }
    }

    static func getDrainWaitTitle(minutes: Int) -> String {
        "Wait up to \(minutes) min"
    }

    static func getContextNoticeTitle(tool: Tool, label: String, percent: Int) -> String {
        "\(tool.displayName) · context \(percent)% — \(label)"
    }

    static func getWarnNoticeBody(warn: Int, save: Int?) -> String {
        let warned = "Past the warning threshold of \(warn)%."
        guard let save else { return warned }

        return "\(warned) The session anchors at \(save)%."
    }

    static func getAnchorNoticeBody(save: Int, drainMinutes: Int?) -> String {
        let past = "Past \(save)%: the session anchors at the end of its turn"
        guard let drainMinutes else { return "\(past)." }

        return "\(past), after its background work (up to \(drainMinutes) min)."
    }

    static func getClearNoticeBody(save: Int, drainMinutes: Int?) -> String {
        let past = "Past \(save)%: the session anchors at the end of its turn"
        let clear = "if nothing stands in the way, clears its context and goes on from its note."
        guard let drainMinutes else { return "\(past) and, \(clear)" }

        return "\(past), after its background work (up to \(drainMinutes) min), and, \(clear)"
    }

    static let aWholeNumber = "a whole number"

    static func getPercentRefusal(_ refusal: PercentRefusal, bounds: PercentBounds) -> String {
        switch refusal {
        case .notAWholeNumber:
            return aWholeNumber
        case .belowLower:
            guard let neighbour = bounds.lower.neighbour else { return getPercentRange(bounds) }

            return "above “\(neighbour.label) \(neighbour.percent)%”"
        case .aboveUpper:
            guard let neighbour = bounds.upper.neighbour else { return getPercentRange(bounds) }

            return "below “\(neighbour.label) \(neighbour.percent)%”"
        }
    }

    static func getPercentRange(_ bounds: PercentBounds) -> String {
        "from \(bounds.lower.percent)% to \(bounds.upper.percent)%"
    }

    static func getNoRoomBelow(_ label: String, percent: Int) -> String {
        "“\(label) \(percent)%” leaves no room below it: raise it first"
    }

    static func getNoRoomAbove(_ label: String, percent: Int) -> String {
        "“\(label) \(percent)%” leaves no room above it: lower it first"
    }
}
