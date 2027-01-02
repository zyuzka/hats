import AppKit

extension AppDelegate {
    static var portList: String {
        GatewayProcess.heldPorts.map(String.init).joined(separator: ",")
    }

    func setGateway(enabled: Bool) {
        guard !enabled else {
            gatewayCommands.dropTheEarlier()
            return applyGateway(enabled: true)
        }
        gatewayCommands.run(
            deciding: { .of(enabled: false, ports: GatewayProcess.heldPorts, sessions: $0) },
            beforeAsking: { [weak self] ask in
                self?.popover.close()
                self?.afterThePopoverSettles(ask)
            },
            hasConfirmed: { HatDialogs.hasConfirmedStoppingTheGateway(cost: $0) },
            then: { [weak self] isConfirmed in
                guard isConfirmed else {
                    Journal.log("gateway.stopDeclined", ["ports": Self.portList])
                    self?.redraw()
                    return
                }
                self?.applyGateway(enabled: false)
            }
        )
    }

    private func applyGateway(enabled: Bool) {
        settings.isGatewayEnabled = enabled
        saveSettings()
        startOrStopTheGateway()
        redraw()
    }

    func applyGatewayPort(_ port: Int) {
        guard settings.isAUsableClaudePort(port) else { return }
        guard settings.isGatewayEnabled else {
            settings.gatewayPort = port
            GatewayProcess.port = port
            saveSettings()
            gatewayEnvironment = GatewayEnvironment.ensure(serving: false)
            redraw()
            return
        }
        let status = GatewayProcess.moveTo(port: port, settle: settleWanted)
        if status.isServing, GatewayProcess.port == port {
            settings.gatewayPort = port
            saveSettings()
            gatewayEnvironment = GatewayEnvironment.ensure(serving: true)
        }
        redraw()
    }

    func applyGatewaySettle(_ seconds: Int) {
        guard AppSettings.isAUsableSettle(seconds), seconds != settings.gatewaySettleSeconds else { return }
        settings.gatewaySettleSeconds = seconds
        saveSettings()
        GatewayProcess.applySettle(TimeInterval(seconds))
        redraw()
    }

    func setKeepsSessionsOnAccountChange(_ isOn: Bool) {
        guard settings.keepsSessionsOnAccountChange != isOn else { return }
        settings.keepsSessionsOnAccountChange = isOn
        GatewayProcess.keepsSessionsOnAccountChange = isOn
        saveSettings()
        GatewayProcess.syncTheCheckFile()
        Journal.log("gateway.keepsSessions", [
            "on": "\(isOn)",
        ])
        redraw()
    }

    func restartGateway() {
        gatewayCommands.run(
            deciding: { .forARestart(ports: GatewayProcess.heldPorts, sessions: $0) },
            beforeAsking: { [weak self] ask in
                self?.popover.close()
                self?.afterThePopoverSettles(ask)
            },
            hasConfirmed: { HatDialogs.hasConfirmedRestartingTheGateway(cost: $0) },
            then: { [weak self] isConfirmed in
                if isConfirmed {
                    self?.startOrStopTheGateway()
                } else {
                    Journal.log("gateway.restartDeclined", ["ports": Self.portList])
                }
                self?.redraw()
            }
        )
    }

    func takeOverProfile() {
        gatewayEnvironment = GatewayEnvironment.takeOver(serving: GatewayProcess.status.isServing)
        settings.foreignProfileResolution = .undecided
        saveSettings()
        redraw()
    }

    func keepMyProfile() {
        settings.foreignProfileResolution = .keepMine
        saveSettings()
        Journal.log("gateway.profileKeptByTheUser")
        redraw()
    }

    func copyVariables() {
        let dialect = ShellProfile.currentTarget()?.dialect ?? .posix
        let block = ShellEnvironment.block(baseURL: GatewayProcess.baseURL, dialect: dialect)
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(block, forType: .string)
    }

    func openLog() {
        RunLoop.main.perform {
            LogOpening.open(
                hiding: Journal.getTroubleOfHidingTheEarlierLines,
                informing: HatDialogs.inform,
                opening: { NSWorkspace.shared.open(Journal.url) }
            )
        }
    }
}
