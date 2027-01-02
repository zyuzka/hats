import AppKit

extension AppDelegate {
    func redraw() {
        var snapshot = HatsSnapshot(autoSwitchWarning: lastAutoSwitchWarning)
        snapshot.header = liveIdentity.display
        let somebodyLooks = popover.isShown || sessions.isVisible
        let chromeNames = somebodyLooks ? ChromeProfiles.names() : [:]
        snapshot.rows = createClaudeRows(chromeNames: chromeNames)
        snapshot.keychain = usage.getKeychainStanding(of: snapshot.rows.map(\.id))
        snapshot.codexRows = codexRows(chromeNames: chromeNames)
        snapshot.codexKeychain = codex.usage.getKeychainStanding(of: snapshot.codexRows.map(\.id))
        if somebodyLooks { seenSessions.lookAgainWhenOld { [weak self] in self?.redraw() } }
        if somebodyLooks, let taken = seenSessions.latest {
            snapshot.everySession = taken
            snapshot.sessions = taken.map { SessionsState.counted($0.filter(\.isInteractive)) } ?? .unknown
        } else {
            snapshot.everySession = popover.model.snapshot.everySession
            snapshot.sessions = popover.model.snapshot.sessions
        }
        snapshot.horizon = SessionHorizon.line(soonestParkedAccessExpiry: store.soonestParkedAccessExpiry)
        snapshot.gateway = GatewayProcess.status
        snapshot.hasFullDiskAccess = FullDiskAccess.isGranted()
        snapshot.gatewaySessions = somebodyLooks ? GatewayProcess.sessionRows : popover.model.snapshot.gatewaySessions
        snapshot.environment = gatewayEnvironment
        dropTheOutdatedCodexPairs()
        snapshot.settings = settings
        snapshot.codexSwitchScope = codexSwitchScope
        snapshot.settingsNotSaved = settingsNotSaved
        snapshot.showTheBanners(
            of: settings,
            keeping: popover.isShown && !popover.isClosing ? popover.model.snapshot : nil
        )
        snapshot.codexAutoSwitchWarning = codexSwitch.lastWarning
        snapshot.version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "dev"
        snapshot.setUpdates(from: updater)
        snapshot.changing = changing
        snapshot.changingOnCodex = changingOnCodex
        snapshot.startAtLogin = LoginItem.currentFace
        snapshot.retiredPort = GatewayProcess.retiredPort
        snapshot.gatewayCheckTrouble = GatewayProcess.checkFileTrouble
        snapshot.portRefusal = GatewayProcess.lastPortRefusal
        snapshot.reducesMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        snapshot.sessionHandoff = handoff.row
        snapshot.showTheCodexPluginRow(of: codexPlugin)
        snapshot.contextRows = SessionWindow.getMenuRows(sessionWindows.windows, now: Date())
        syncTheCodexGatewayIfItsInputsMoved()
        snapshot.codexGateway = codexGatewayFace
        snapshot.autoCompactWindow = autoCompactWindow
        syncTheCodexWindow()
        snapshot.codexWindowOverrides = codexCompact.overrides
        contextChannel.setThresholds(settings.contextThresholds, limits: settings.limitThresholds, at: Date())
        snapshot.thresholdsNotWritten = contextChannel.notWritten
        popover.model.snapshot = snapshot
        writeTheHatUsage()

        if let blink {
            blink.show(snapshot.markState, blinking: settings.blinksTheCursorInTheMenuBar)
        } else {
            statusItem.button?.image = Mark.image(state: snapshot.markState)
        }
        statusItem.button?.title = snapshot.menuBarTitle
        statusItem.button?.setAccessibilityLabel(snapshot.menuBarAccessibilityLabel)
        let sighting = BannerSighting.of(popoverShown: popover.isShown,
                                         popoverClosing: popover.isClosing,
                                         hasBanner: changing == nil
                                             && snapshot.banner(on: settings.popoverTab) != nil)
        if sighting == .seen { markBannerSeen(on: settings.popoverTab) }
    }

    func createClaudeRows(chromeNames: [String: String] = [:]) -> [HatRowState] {
        ClaudeDoors.claudeRows(store.accounts, live: liveIdentity.email) { hat, isWearing in
            HatRowState(
                hat: isWearing ? hat.withTheEndOfTheLiveLogin(settings.wornLogin) : hat,
                isWearing: isWearing,
                usage: usage.readings[hat.id],
                usageTrouble: usage.troubles[hat.id],
                hasNoLimits: usage.withoutLimits.ids.contains(hat.id),
                largeLogin: usage.largeLogins.findSize(of: hat.id),
                anotherOwner: findLoginOfAnotherOwner(for: hat),
                roomSeenAt: usage.getRoomSeenAt(hat.id),
                roseWhileParked: usage.roseWhileParked[hat.id],
                week: weekly.memory.findSighting(of: hat.id, readings: usage.readings, fresh: usage.freshInTheLastPoll),
                chromeNames: chromeNames
            )
        }
    }

    func showTheContextRows() {
        popover.model.snapshot.contextRows = SessionWindow.getMenuRows(sessionWindows.windows, now: Date())
        checkTheAutoCompactWindowOfNewModels()
    }

    private func markBannerSeen(on tool: Tool) {
        let key: WritableKeyPath<AppSettings, AutoSwitchRecord?> =
            tool == .codex ? \.codexAutoSwitchRecord : \.autoSwitchRecord
        guard var record = settings[keyPath: key], !record.seenInPopover else { return }
        record.seenInPopover = true
        settings[keyPath: key] = record
        saveSettings()
    }

    func saveSettings() {
        settingsNotSaved = settings.findTroubleSaving()
        if let settingsNotSaved { Journal.log("settings.notSaved", ["reason": settingsNotSaved]) }
    }

    func rememberTheWeek() {
        let liveIDs = WeeklyRecord.findLiveIDs(store.accounts.map(\.id), indexIsUnusable: store.indexUnusable != nil)
        weekly.forget(usage.parkedHatsWithAnothersLogin)
        let fresh = usage.freshInTheLastPoll.subtracting(usage.hatsWithAnothersLogin)
        switch weekly.noteAPoll(usage.readings, fresh: fresh, liveIDs: liveIDs) {
        case .failed(let reason):
            guard lastWeeklyFailure.shouldWrite(reason) else { return }
            Journal.log("weekly.notSaved", ["reason": reason])
        case .written, .unchanged:
            lastWeeklyFailure.clear()
        case .heldBecauseTheHatsAreUnknown:
            break
        }
    }

    func startOrStopTheGateway() {
        guard settings.isGatewayEnabled else {
            GatewayProcess.stop()
            gatewayEnvironment = GatewayEnvironment.ensure(serving: false)
            return
        }
        let status = GatewayProcess.restart(on: settings.gatewayPort, settle: settleWanted)
        gatewayEnvironment = GatewayEnvironment.ensure(serving: status.isServing)
    }

    func redrawAndDecide() {
        CodexServiceStaleLogin.shared.recheckIfNeeded()
        loginEnd.noteAPoll()
        redraw()
        releaseTheRetiredListenerIfNothingNeedsIt()
        GatewayProcess.syncTheCheckFile()
        decideAutoSwitch(from: .aPollLanded)
        checkTheAutoCompactWindowOfNewModels()
    }

    func releaseTheRetiredListenerIfNothingNeedsIt() {
        RetiredListenerRelease(
            find: { GatewayProcess.retiredListener },
            look: { [seenSessions] in seenSessions.look(then: $0) },
            close: { [weak self] in
                GatewayProcess.closeTheRetiredListener()
                self?.redraw()
            }
        ).start()
    }
}
