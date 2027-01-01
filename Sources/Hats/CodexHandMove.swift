import Foundation

enum CodexMoveAnswer: Equatable {
    case once
    case always
    case cancel
}

struct CodexMoveQuestion: Equatable {
    static let keys = PromptKeys.enterCancels

    let from: String?
    let to: String
    let canBeRemembered: Bool

    private var answers: [CodexMoveAnswer] { canBeRemembered ? [.once, .always, .cancel] : [.once, .cancel] }

    var prompt: HatPrompt {
        HatPrompt(
            title: HatsCopy.getCodexMoveTitle(from: from, to: to),
            text: HatsCopy.getCodexMoveText(from: from, to: to),
            buttons: answers.map(HatsCopy.getCodexMoveButton),
            isStacked: true
        )
    }

    func getAnswer(_ button: Int) -> CodexMoveAnswer { answers.indices.contains(button) ? answers[button] : .cancel }
}

struct CodexHandMove {
    let lookAtTheLogin: () -> Void
    let worn: () -> String?
    let hats: () -> [CodexTicket]
    let threads: () -> Int
    let allowed: () -> CodexSwitchScope
    let settle: (@escaping () -> Void) -> Void
    let ask: (CodexMoveQuestion) -> CodexMoveAnswer
    let allow: (CodexAllowedPair) -> Void
    let redraw: () -> Void
    let journaling: (String, [String: String]) -> Void

    func start(_ hat: Account, _ asked: HandWear.Asked, go: @escaping (HandWear.Asked) -> Void) {
        guard hat.wornTool == .codex, threads() > 0 else { return go(asked) }
        let id = hat.id
        lookAtTheLogin()
        let seen = worn()
        guard asked.over == nil || asked.over == seen else {
            return cancel(id, from: seen, because: "theWornHatChanged")
        }
        guard seen != id, let next = ticket(id) else { return go(asked) }
        let here = seen.flatMap(ticket)
        let member = here.map(CodexMember.init)
        guard !allowed().allowsGoing(from: member, to: CodexMember(next)) else {
            return go(.init(over: seen, shownIn: asked.shownIn, isAnswered: false))
        }
        let pair = member.flatMap { CodexAllowedPair.of($0, CodexMember(next)) }
        settle {
            let names = hats().map(CodexNamed.init)
            let answer = ask(CodexMoveQuestion(
                from: here.map { names.getTitle(of: $0.id) ?? $0.title },
                to: names.getTitle(of: id) ?? next.title,
                canBeRemembered: pair != nil
            ))
            guard answer != .cancel else { return cancel(id, from: seen, because: "declined") }
            lookAtTheLogin()
            guard worn() == seen, seen.flatMap(ticket)?.owner == here?.owner else {
                return cancel(id, from: seen, because: "theWornHatChanged")
            }
            guard let now = ticket(id), now.owner == next.owner, !now.needsSignIn else {
                return cancel(id, from: seen, because: "theChosenHatChanged")
            }
            if answer == .always, let pair { allow(pair) }
            go(.init(over: seen, shownIn: asked.shownIn, isAnswered: true))
        }
    }

    private func ticket(_ id: String) -> CodexTicket? { hats().first { $0.id == id } }

    private func cancel(_ id: String, from seen: String?, because reason: String) {
        journaling("codex.move.cancelled", [
            "from": seen.map(JournalPrivacy.getShortNumber) ?? "-",
            "reason": reason,
            "to": JournalPrivacy.getShortNumber(id),
        ])
        redraw()
    }
}

extension HandWear.Asked {
    func createLeaveCheck(
        expecting owner: CodexOwner?,
        threads: @escaping () -> Int,
        rule: @escaping CodexLeaveCheck
    ) -> CodexLeaveCheck {
        isAnswered ? { $0 == owner } : { threads() == 0 || rule($0) }
    }
}
