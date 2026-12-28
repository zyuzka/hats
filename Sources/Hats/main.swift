import AppKit

final class AppDelegate: NSObject, NSApplicationDelegate {
    let store = AccountStore.createLive()
    let popover = HatsPopover()
    let sessions = LiveSessionsWindow()
    let releases = ReleasesWindow()
    let settingsWindow = SettingsWindow()
    let usage = AutoSwitchWatch(wakes: NSWorkspace.shared.notificationCenter)
    lazy var login = LoginFlow(store: store)
    lazy var codex = CodexHats(world: .real(keychain: store.keychain))

    var statusItem: NSStatusItem!
    var blink: MarkBlink?
    var liveIdentity: LiveIdentity = .unreadable
    var settings = AppSettings.loaded()
    var settingsNotSaved: String?
    var weekly = WeeklyRecord()
    var lastWeeklyFailure = NoteOnChange()
    var hatUsage = HatUsageFile()
    var lastHatUsageFailure = NoteOnChange()
    let sessionWindows = SessionWindows(folder: SessionWindows.defaultFolder)
    let contextChannel = ContextThresholdsChannel(launchedAt: Date())
    lazy var codexCompact = CodexCompactLimitSync(whenOverridesChange: { [weak self] in self?.redraw() })
    let codexContinue = CodexContinueRun()
    var lastSyncFailure: String?
    var lastAutoSwitchHold: AutoSwitchHold?
    var lastAutoSwitchNowhere = NoteOnChange()
    var lastAutoSwitchWarning: AutoSwitchWarning?
    var lastAnnouncedWarning: AutoSwitchWarning?
    var codexSwitch = CodexAutoSwitchMemory()
    var pollsLanded = 0
    var pollsOnHeaders = PollsOnHeaders()
    var gatewayEnvironment: GatewayEnvironmentReport?
    var autoCompactWindow: AutoCompactWindowCheck?
    var sessionModels = SessionModels()
    var checkedModels: Set<String> = []
    var changing: String?
    var lookAtTheProcessTable: [Session]??
    var updater: AppUpdater?
    let handoffWork = SessionHandoffWork(world: .real)
    lazy var handoff = SessionHandoffFlow(
        own: SessionHandoffProvenance.bundledVersion,
        perform: { [handoffWork] work in handoffWork.perform(work) },
        onMain: { DispatchQueue.main.async(execute: $0) },
        ask: { PromptWindow.ask($0, keys: .enterPicksTheFirst) == 0 },
        inform: { HatDialogs.inform($0, $1) },
        show: { [weak self] in self?.redraw() }
    )
    lazy var codexPlugin = CodexPluginFlow.real(CodexPluginProvenance.bundledVersion) { [weak self] in self?.redraw() }

    func withOneLookAtTheProcessTable(_ body: () -> Void) {
        guard lookAtTheProcessTable == nil, wantsTheProcessTable else {
            body()
            return
        }
        lookAtTheProcessTable = .some(SessionDiscovery.everySessionSeenRecently())
        defer { lookAtTheProcessTable = nil }
        body()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        EditMenu.install()
        QuitOnSignal.install()
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        statusItem.button?.target = self
        statusItem.button?.action = #selector(markClicked)
        statusItem.button?.sendAction(on: [.leftMouseUp, .rightMouseUp])
        let blink = MarkBlink(button: statusItem.button)
        blink.watchTheSystem()
        self.blink = blink

        Notifier.askOnce()
        Notifier.listen { [weak self] in self?.showSettings(on: .context) }

        GatewayProcess.port = settings.gatewayPort
        GatewayProcess.keepsSessionsOnAccountChange = settings.keepsSessionsOnAccountChange
        listenToUsageHeaders()
        startOrStopTheGateway()

        popover.model.actions = self
        popover.willShow = { [weak self] in
            let openedAt = Date()
            self?.store.lastLiveRead = nil
            self?.withOneLookAtTheProcessTable {
                self?.releaseTheRetiredListenerIfNothingNeedsIt()
                self?.syncWithWorld(reportingErrors: false)
                self?.decideEverySwitch(from: .thePopoverOpened)
            }
            self?.askTheSilentKeychainAgain(since: openedAt)
        }
        login.liveLoginMoved = { [weak self] identity in self?.redraw(ifTheLiveLoginMoved: identity) }
        login.syncWithWorld = { [weak self] reporting, claim in
            self?.syncWithWorld(reportingErrors: reporting, claiming: claim)
        }
        login.lastTrouble = { [weak self] in self?.lastSyncFailure }
        login.signInSettled = { [weak self] in
            guard let self else { return }
            Journal.log("usage.pollAfterASignIn")
            usage.poll(hatsForUsage(), from: .person)
        }

        usage.onAuthObservation = { [weak self] refused, accepted in
            self?.store.noteAuthObservation(refused: refused, accepted: accepted)
        }
        usage.onRenewals = { [weak self] renewals in self?.store.setRenewed(renewals) ?? [] }
        usage.onReadings = { [weak self] _ in
            self?.rememberTheWeek()
            self?.redrawAndDecide()
        }
        usage.knownHats = { [weak self] in self?.store.claudeHats ?? [] }
        usage.onAnothersLiveLogin = { [weak self] in self?.syncWithWorld(reportingErrors: false) }
        store.heldRenewals = { [weak self] in self?.usage.memory.held ?? HeldRenewals() }
        store.onHeldRenewalStored = { [weak self] in self?.usage.noteHeldRenewalStored($0, in: $1) }
        usage.start(hats: { [weak self] in self?.hatsForUsage() ?? [] })
        sessionWindows.onChange = { [weak self] in self?.showTheContextRows() }
        CodexServiceStaleLogin.shared.onChange = { [weak self] in
            DispatchQueue.main.async { self?.showTheCodexGateway() }
        }
        sessionWindows.start()
        startTheContextChannel()
        startTheUpdater()
        startTheCodexHats()
        DockPresence.watch()

        redraw()
        DispatchQueue.main.async { [weak self] in self?.syncWithWorld() }
        offerThePluginUpdateOnce()
    }

    func applicationWillTerminate(_ notification: Notification) {
        usage.stop()
        noteTheLostCodexAnswers()
        blink?.stop()
        stopEveryGateway()
    }

    @objc private func markClicked() {
        guard let button = statusItem.button else { return }
        switch MarkClick.of(NSApp.currentEvent) {
        case .menu:
            showSettings(on: nil)
        case .popover:
            popover.toggle(relativeTo: button)
        }
    }

    func redraw(ifTheLiveLoginMoved identity: LiveIdentity) {
        guard !popover.isShown, identity.isASettledChange(from: liveIdentity) else { return }
        liveIdentity = identity
        redraw()
    }

    func redrawAfterTheLiveSlotMayHaveMoved() {
        liveIdentity = store.liveIdentity()
        redraw()
    }
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
