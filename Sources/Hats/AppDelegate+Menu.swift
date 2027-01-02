import AppKit

extension AppDelegate {
    func openSessions() {
        popover.close()
        afterThePopoverSettles { [weak self] in
            guard let self else { return }
            self.sessions.show(model: self.popover.model)
        }
    }

    func showSettings(on tab: SettingsTab?) {
        popover.close()
        afterThePopoverSettles { [weak self] in
            guard let self else { return }
            self.checkTheAutoCompactWindow()
            self.redraw()
            self.settingsWindow.show(model: self.popover.model, on: tab)
            self.handoff.refresh(then: nil)
            self.codexPlugin.refresh(then: nil)
        }
    }

    func toggleStartAtLogin() {
        do {
            Journal.log(try LoginItem.perform(LoginItem.currentFace.action))
        } catch {
            Journal.log("loginItem.failed", ["reason": error.localizedDescription])
            RunLoop.main.perform { HatDialogs.present(error, title: "Could not change the login item") }
        }
        redraw()
    }

    func toggleHatNameInTheMenuBar() {
        settings.showsHatNameInTheMenuBar.toggle()
        saveSettings()
        redraw()
    }

    func toggleTheBlinkingCursor() {
        settings.blinksTheCursorInTheMenuBar.toggle()
        saveSettings()
        redraw()
    }

    func setUsageDisplay(_ display: UsageDisplay) {
        guard settings.usageDisplay != display else { return }
        settings.usageDisplay = display
        saveSettings()
        redraw()
    }

    func setPopoverTab(_ tool: Tool) {
        guard settings.popoverTab != tool else { return }
        settings.popoverTab = tool
        saveSettings()
        redraw()
    }

    func showReleases() {
        popover.close()
        afterThePopoverSettles { [weak self] in
            guard let self else { return }
            self.releases.show(running: self.popover.model.snapshot.version)
        }
    }

    func startTheUpdater() {
        let decide: ([Session]?) -> GatewayStopDecision = { [weak self] in
            .getForAnUpdate(
                ports: GatewayProcess.heldPorts,
                sessions: $0,
                codexThreads: self?.codexThreadsThroughTheGateway ?? 0
            )
        }
        updater = SparkleUpdates.createIfConfigured(
            decideTheRestart: { [seenSessions] in
                guard !GatewayProcess.heldPorts.isEmpty else { return decide([]) }

                return seenSessions.fresh.map(decide)
            },
            decideAfterALook: { [seenSessions] use in seenSessions.look { use(decide($0)) } }
        )
        updater?.whenCanCheckNowChanges = { [weak self] in self?.redraw() }
        updater?.start()
    }

    func checkForUpdates() {
        popover.close()
        afterThePopoverSettles { [weak self] in self?.updater?.checkNow() }
    }

    func toggleAutomaticUpdateChecks() {
        guard let updater else { return }
        AppUpdates.toggleAutomaticChecks(of: updater) { Journal.log($0, $1) }
        redraw()
    }

    var codexThreadsThroughTheGateway: Int {
        codex.gateway.isServing ? codex.gateway.state.threadIDs.count : 0
    }

    func quit() { quitting.quit() }

    func createQuitFlow() -> QuitFlow {
        QuitFlow(
            turns: store.turns,
            look: { [seenSessions] use in
                seenSessions.look { live in RunLoop.main.perform { use(live) } }
            },
            findCost: { [unowned self] live in
                let costs = [
                    HatsCopy.quitCost(live.map(SessionsState.counted) ?? .unknown),
                    HatsCopy.codexQuitCost(threads: codexThreadsThroughTheGateway),
                ].compactMap { $0 }

                return costs.isEmpty ? nil : costs.joined(separator: " ")
            },
            confirm: { [unowned self] cost, answer in
                popover.close()
                afterThePopoverSettles { answer(HatDialogs.hasConfirmedQuit(cost: cost)) }
            },
            terminate: { NSApp.terminate(nil) }
        )
    }
}
