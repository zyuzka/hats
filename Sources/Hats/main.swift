import AppKit

final class AppDelegate: NSObject, NSApplicationDelegate {
    let store = AccountStore.createLive()
    let popover = HatsPopover()
    let sessions = LiveSessionsWindow()
    let releases = ReleasesWindow()
    let settingsWindow = SettingsWindow()
    let usage = AutoSwitchWatch(wakes: NSWorkspace.shared.notificationCenter)
    lazy var login = LoginFlow(store: store, processFile: SignInProcess.url)
    lazy var shownLogin = ShownLoginDesk(store: store)
    lazy var codex = CodexHats(world: .real(keychain: store.keychain))

    var statusItem: NSStatusItem!
    var blink: MarkBlink?
    var settings = AppSettings.loaded()
    var settingsNotSaved: String?
    var weekly = WeeklyRecord()
    var lastWeeklyFailure = NoteOnChange()
    var previousLoginNotice = PreviousLoginNotice()
    var hatUsage = HatUsageFile()
    var lastHatUsageFailure = NoteOnChange()
    let sessionWindows = SessionWindows(folder: SessionWindows.defaultFolder)
    let contextChannel = ContextThresholdsChannel(launchedAt: Date())
    lazy var codexCompact = CodexCompactLimitSync(whenOverridesChange: { [weak self] in self?.redraw() })
    let codexContinue = CodexContinueRun()
    var lastAutoSwitchHold: AutoSwitchHold?
    var lastAutoSwitchNowhere = NoteOnChange()
    var lastAutoSwitchWarning: AutoSwitchWarning?
    var lastAnnouncedWarning: AutoSwitchWarning?
    var codexSwitch = CodexAutoSwitchMemory()
    var handWornClicks = HandWornClicks()
    var pollsLanded = 0
    var pollsOnHeaders = PollsOnHeaders()
    var gatewayEnvironment: GatewayEnvironmentReport?
    var autoCompactWindow: AutoCompactWindowCheck?
    var sessionModels = SessionModels()
    var checkedModels: Set<String> = []
    var changing: String?
    var changingOnCodex: String?
    let seenSessions = SeenSessions()
    lazy var gatewayCommands = GatewayCommands { [seenSessions] in seenSessions.look(then: $0) }
    lazy var quitting = createQuitFlow()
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
        GatewayProcess.lastKnownAccount = { [store] in store.lastWornAddress }
        startOrStopTheGateway()

        popover.model.actions = self
        popover.willShow = { [weak self] in
            let openedAt = Date()
            self?.store.lastLiveRead = nil
            self?.redraw()
            self?.releaseTheRetiredListenerIfNothingNeedsIt()
            self?.shownLogin.syncWithTheCurrentConfiguration(reportingErrors: false) { [weak self] _ in
                self?.decideEverySwitch(from: .thePopoverOpened)
                self?.askTheSilentKeychainAgain(since: openedAt)
            }
        }
        popover.didClose = { [weak self] in
            guard let self else { return }
            popover.model.snapshot.showTheBanners(of: settings, keeping: nil)
        }
        attachTheShownLogin()
        login.inFlight.endTheEarlierInTime()
        store.findRememberedLogin = { [weak self] in self?.settings.wornLogin }
        store.findSaidOwner = { [weak self] login in
            self?.usage.memory.owners.getIdentity(of: SeenLogin(token: login.accessToken, isWorn: true))
        }
        usage.rememberedLogin = { [weak self] in self?.settings.wornLogin }
        login.signInSettled = { [weak self] in
            guard let self else { return }
            previousLoginNotice.forget()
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
        DispatchQueue.main.async { [weak self] in
            self?.shownLogin.syncWithTheCurrentConfiguration(reportingErrors: true) { _ in return }
        }
        offerThePluginUpdateOnce()
    }

    func applicationWillTerminate(_ notification: Notification) {
        store.turns.stop()
        usage.stop()
        noteTheLostCodexAnswers()
        usage.noteTheRenewalsLostAtTheQuit()
        store.takeTheRenewalNews()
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
}

let app = NSApplication.shared
app.setActivationPolicy(.accessory)
let runningCopy = RunningCopy.claimOrQuit()
Journal.hideWhatWasWritten()
AccountsFile.closeToOthers()
let delegate = AppDelegate()
app.delegate = delegate
app.run()
