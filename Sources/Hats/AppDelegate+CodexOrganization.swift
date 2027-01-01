import AppKit

extension AppDelegate {
    func askBeforeAnotherCodexOrganization(
        _ hat: Account,
        from: HandWear.From,
        asked: HandWear.Asked,
        go: @escaping (HandWear.Asked) -> Void
    ) {
        guard hat.wornTool == .codex else { return go(asked) }
        codexHandMove.start(hat.id, asked) { [weak self] asked in
            if from == .switchBack { self?.dropTheCodexSwitchBack() }
            go(asked)
        }
    }

    private var codexHandMove: CodexHandMove {
        CodexHandMove(
            lookAtTheLogin: { [weak self] in self?.noticeTheWornCodexHat() },
            worn: { [weak self] in self?.store.codexActiveID },
            ticket: { [weak self] id in self?.store.codexTickets.first { $0.id == id } },
            threads: { [weak self] in self?.codexGatewayFace.threads ?? 0 },
            allowed: { [weak self] in self?.settings.codexAllowedPairs ?? CodexAllowedPairs() },
            settle: { [weak self] work in
                guard let self else { return }
                PopoverSettle.run(
                    isShown: self.popover.isShown,
                    close: { self.popover.close() },
                    later: self.afterThePopoverSettles,
                    work: work
                )
            },
            ask: { HatDialogs.ask($0) },
            allow: { [weak self] pair in
                guard let self else { return }
                self.settings.codexAllowedPairs.allow(pair)
                self.saveSettings()
                self.noteTheCodexPair(pair, as: "codex.pair.allowed")
            },
            redraw: { [weak self] in self?.redraw() },
            journaling: { Journal.log($0, $1) }
        )
    }

    func removeCodexPair(_ pair: CodexAllowedPair) {
        settings.codexAllowedPairs.remove(pair)
        saveSettings()
        noteTheCodexPair(pair, as: "codex.pair.removed")
        redraw()
    }

    func dropTheOutdatedCodexPairs() {
        var kept = settings.codexAllowedPairs
        kept.dropOutdated(among: store.codexTickets.map(CodexMember.init))
        guard kept != settings.codexAllowedPairs else { return }
        settings.codexAllowedPairs = kept
        saveSettings()
        Journal.log("codex.pair.outdated", ["left": String(kept.pairs.count)])
    }

    func tellTheCodexLimit(_ limit: CodexLimitReached) {
        let now = Date()
        let hats = limit.findHatsWithRoom(in: codexRows(chromeNames: [:]), at: now)
        guard hats.isEmpty || codexSwitch.roomNotices.shouldTell(about: hats, at: now) else { return }
        let text = HatsCopy.getCodexLimit(limit, withRoom: hats)
        Notifier.post(title: text.0, body: text.1)
    }

    private func noteTheCodexPair(_ pair: CodexAllowedPair, as operation: String) {
        Journal.log(operation, [
            "one": JournalPrivacy.getShortNumber(pair.one.hat),
            "other": JournalPrivacy.getShortNumber(pair.other.hat),
        ])
    }
}

extension HatDialogs {
    static func ask(_ question: CodexMoveQuestion) -> CodexMoveAnswer {
        question.getAnswer(PromptWindow.ask(question.prompt, keys: CodexMoveQuestion.keys))
    }
}
