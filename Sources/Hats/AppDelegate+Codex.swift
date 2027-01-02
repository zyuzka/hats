import AppKit

extension AppDelegate {
    func startTheCodexHats() {
        offerTheCodexPluginUpdateOnce()
        noticeTheWornCodexHat()
        listenToTheCodexGateway()
        syncTheCodexGateway()
        codex.start(every: usage.interval) { [weak self] in
            self?.noticeTheWornCodexHat()
            self?.renewTheParkedCodexHats()
            self?.syncTheCodexGateway()
            self?.renewTheWornCodexHat()
        }
        codex.startReadingUsage(every: CodexUsagePoll.interval) { [weak self] in
            self?.codexSwitch.failures.aTimerPollCame()
            self?.readTheCodexUsage()
        }
    }

    func readTheCodexUsage() {
        codex.usage.poll(store.codexTickets, worn: store.codexActiveID) { [weak self] in self?.codexUsageLanded() }
    }

    private func codexUsageLanded() {
        redraw()
        decideCodexAutoSwitch(from: .aPollLanded)
    }

    func askTheSilentKeychainAgain(since openedAt: Date) {
        usage.askTheSilentKeychainAgain(
            hatsForUsage(),
            since: openedAt,
            knowing: store.lastLiveRead
        )
        store.lastLiveRead = nil
        codex.usage.askTheSilentKeychainAgain(
            { [store] in (store.codexTickets, store.codexActiveID) },
            then: { [weak self] in self?.codexUsageLanded() }
        )
    }

    func noticeTheWornCodexHat() {
        let before = store.codexActiveID
        do {
            store.noticeCodexLive(try CodexHome.real.readLive())
        } catch {
            Journal.log("codex.liveUnread", ["reason": error.localizedDescription])
        }
        if store.codexActiveID != before { dropTheCodexSwitchBack() }
        codex.desk.noteWorn(store.codexActiveID)
    }

    func renewTheParkedCodexHats(forcing: Set<String> = []) {
        codex.desk.renew(store.codexTickets, forcing: forcing) { [weak self] results in
            guard let self, !results.isEmpty else { return }
            self.store.noteCodexRenewals(results)
            self.redraw()
        }
    }

    func noteTheLostCodexAnswers() {
        for id in codex.desk.heldIDs() { Journal.log("codex.renew.lost", ["hat": String(id.prefix(8))]) }
        store.noteTheQuit(of: codex.desk)
    }

    func codexRows(chromeNames: [String: String]) -> [HatRowState] {
        ClaudeDoors.codexRows(
            store.accounts,
            worn: store.codexActiveID,
            usage: codex.usage.book,
            chromeNames: chromeNames
        )
    }

    func wearCodex(
        _ id: String,
        over expected: CodexOwner?,
        asked: HandWear.Asked,
        then done: @escaping (Bool) -> Void
    ) {
        guard let hat = store.codexHats.first(where: { $0.id == id }),
              let ticket = store.codexTicket(hat) else { return done(false) }
        changingOnCodex = id
        redraw()
        let broker = codex.gateway.broker
        codex.desk.wear(
            ticket,
            among: store.codexTickets,
            over: expected,
            mayLeave: broker.createLeaveCheck(to: ticket, when: asked.createLeaveCheck(
                expecting: expected,
                threads: { [run = codex.gateway] in run.openThreads },
                rule: broker.createPairsCheck(to: ticket)
            )),
            written: { [weak self] in self?.noteTheWrittenCodexWear($0, of: id, then: done) },
            then: { [weak self] result, renewed in
                guard let self else { return }
                self.changingOnCodex = nil
                switch result {
                case .success:
                    self.store.noteCodexRenewals(renewed)
                case .failure(let error):
                    done(false)
                    if case CodexError.liveMoved = error, expected != nil { break }
                    RunLoop.main.perform { HatDialogs.present(error) }
                }
                self.redraw()
            }
        )
    }

    private func noteTheWrittenCodexWear(_ worn: CodexWorn, of id: String, then done: (Bool) -> Void) {
        let recorded = Result { try store.noteCodexWear(id, outcome: worn, renewed: []) }
        done(HandWear.hasChanged(by: .success(worn)))
        dropTheCodexSwitchBack()
        if case .failure(let error) = recorded {
            let notSaved = WornButNotSaved(cause: error)
            RunLoop.main.perform { HatDialogs.present(notSaved, title: HandWear.getTitle(of: notSaved)) }
        }
        redraw()
    }
}
