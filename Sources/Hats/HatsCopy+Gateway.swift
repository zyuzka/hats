import Foundation

extension HatsCopy {
    static let keepSessionsLabel = "Don't ask in open sessions after a change"
    static let keepSessionsShort = "The conversation goes on under the new hat, also in another organization."
    static let gatewayAdvanced = "ports, delay, shell profile, restart"
    static let keepSessionsDetail =
        "Claude Code asks before an open session goes on under another account, and stops until you answer. With "
            + "this on it does not ask: the session and its whole conversation go on under the hat you wear, also "
            + "one of another organization. There Claude cannot use its earlier thinking, the next answer can be "
            + "slower and use more, and Anthropic can refuse the conversation. "
            + "It works for sessions started through the gateway from a new shell."

    static func getKeepSessionsWarnings(_ snapshot: HatsSnapshot) -> [String] {
        var warnings: [String] = []
        if let reason = snapshot.settingsNotSaved {
            warnings.append(
                "Hats could not save its settings, so this switch may be different when Hats starts again: \(reason)"
            )
        }
        if snapshot.settings.keepsSessionsOnAccountChange, hasNoBlockInTheProfile(snapshot) {
            warnings.append(
                "Hats has no up-to-date block of its own in your shell profile, so this switch works only where you "
                    + "added the block yourself with Copy variables."
            )
        }

        return warnings
    }

    private static func hasNoBlockInTheProfile(_ snapshot: HatsSnapshot) -> Bool {
        snapshot.gateway.isServing && snapshot.environment?.isWarning == true
    }

    static func getGatewayCheckTrouble(_ reason: String) -> String {
        "Hats could not bring gateway-check.sh in its folder up to date (\(reason)). New shells may not go through "
            + "the gateway, or may follow an earlier setting."
    }

    static let gatewayPortLabel = "Claude gateway port"
    static let codexGatewayPortLabel = "Codex gateway port"
    static let settleLabel = "Settle"

    static func retiredListener(port: Int, dependants: Int?, keptByTheTypedPort: Bool) -> String {
        let who: String
        switch dependants {
        case nil: who = "sessions that could not be counted"
        case 0: who = "no live session"
        case 1: who = "1 live session"
        case let some?: who = "\(some) live sessions"
        }
        return keptByTheTypedPort
            ? "port \(port) is still listening for \(who) — applying it moves back to that listener"
            : "port \(port) is still listening for \(who) — applying a different port closes it"
    }

    static func followsASwitch(settleSeconds: Int) -> String {
        guard settleSeconds > 0 else { return "at the latest at its next request after a switch" }
        return "at the latest at its first request \(settleSeconds) s after a switch"
    }

    static func gatewayRunDetail(_ status: GatewayProcess.Status, settleSeconds: Int) -> String {
        switch status {
        case .running:
            return "serving — a session started through it moves "
                + followsASwitch(settleSeconds: settleSeconds)
        case .notRunning: return "off — a session of an older Claude Code changes hats only at its next token renewal"
        case .failed(let reason): return "could not start: \(reason)"
        }
    }

    static func whenSessionsChangeHats(settleSeconds: Int) -> String {
        "Newer versions of Claude Code change within seconds. A session started through the gateway changes "
            + followsASwitch(settleSeconds: settleSeconds)
            + ", every other session at its next token renewal."
    }

    static func getRangeRefusal(_ field: PlainSettingsField) -> String {
        switch field {
        case .port:
            return "from \(AppSettings.portRange.lowerBound) to \(AppSettings.portRange.upperBound)"
        case .settle:
            return "from \(AppSettings.settleRange.lowerBound) to \(AppSettings.settleRange.upperBound) s"
        case .codexWindow:
            let range = CodexCompactLimit.windowRange
            return "from \(range.lowerBound) to \(range.upperBound) tokens"
        case .keepNotes:
            let range = ContextThresholds.keepNotesRange
            return "from \(range.lowerBound) to \(range.upperBound) days"
        }
    }

    static func settleWarning(settleSeconds: Int) -> String? {
        guard AppSettings.isAUsableSettle(settleSeconds) else { return nil }
        guard AppSettings.isBelowTheDefaultSettle(settleSeconds) else { return nil }
        return "below \(Int(GatewayRefusal.defaultSettle)) s a session is refused while its own "
            + "credential cache may still hold the token that just failed — measured at 2 s it "
            + "re-read the keychain and moved on the next request, one refusal per session, but "
            + "that is one measurement rather than a guarantee"
    }

    static func gatewayStopCost(ports: [Int], sessions: [Session]?) -> String? {
        cost(
            ports: ports,
            sessions: sessions,
            ending: "Turning the gateway off closes the port they are pointed at, and nothing takes "
                + "its place. A session cannot reach Claude until the gateway is back on the same "
                + "port, or until you unset the gateway variables in that session's shell and start "
                + "the session again."
        )
    }

    static func gatewayRestartCost(ports: [Int], sessions: [Session]?) -> String? {
        cost(
            ports: ports,
            sessions: sessions,
            ending: "Restarting closes the listener and opens it again on the same port. A request "
                + "that lands in between fails, and if the port cannot be taken back the gateway "
                + "stays down until it can."
        )
    }

    static func getUpdateInstallCost(ports: [Int], sessions: [Session]?) -> String? {
        guard !ports.isEmpty else { return nil }
        let ending = "Installing the update quits Hats and opens the new version. A request going through "
            + "the gateway at that moment is cut off, and if the new version cannot take the port "
            + "back the gateway stays down until it can. Later installs the update the next time "
            + "Hats quits."
        let unread = (sessions ?? []).filter { $0.route == .unknown }
        guard !unread.isEmpty else { return cost(ports: ports, sessions: sessions, ending: ending) }
        let pids = unread.map(\.pid).sorted().map(String.init).joined(separator: ", ")
        let noun = "\(unread.count) session\(unread.count == 1 ? "" : "s")"
        let unreadNote = "The settings of \(noun) (pid \(pids)) could not be read, so Hats cannot tell "
            + "whether \(unread.count == 1 ? "it runs" : "they run") through the gateway. \(ending)"

        return cost(ports: ports, sessions: sessions, ending: unreadNote) ?? unreadNote
    }

    static let updateWaitsForQuit =
        "The update is downloaded and installs the next time Hats quits. Installing it now quits Hats "
            + "and opens the new version."

    private static func cost(ports: [Int], sessions: [Session]?, ending: String) -> String? {
        guard let sessions else {
            return "The process table could not be read, so Hats cannot say what is running through "
                + "the gateway. \(ending)"
        }
        let dependants = GatewayRetirement.dependants(onAnyOf: ports, among: sessions)
        guard !dependants.isEmpty else { return nil }
        let noun = "\(dependants.count) live session\(dependants.count == 1 ? "" : "s")"
        let pids = dependants.map(\.pid).sorted().map(String.init).joined(separator: ", ")
        return "\(noun) running through the gateway (pid \(pids)). \(ending)"
    }

    static func gateway(_ status: GatewayProcess.Status) -> String {
        switch status {
        case .running: return "Gateway on \(GatewayProcess.port)"
        case .notRunning: return "Gateway is off — sessions may change hats late"
        case .failed(let reason): return "Gateway could not start: \(reason)"
        }
    }
}
