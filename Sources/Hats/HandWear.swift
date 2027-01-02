import Foundation

enum HandWear {
    enum From: String {
        case menu
        case switchBack
    }

    struct Sighting: Equatable {
        let worn: String?
        let vacationSince: Date?
    }

    struct Asked {
        let over: String?
        let shownIn: CLIConfiguration?
        let isAnswered: Bool
    }

    static func shouldAsk(_ hat: Account, from: From) -> Bool {
        from == .menu && hat.vacationSince != nil
    }

    static func isStale(asked: Sighting, now: Sighting) -> Bool { asked != now }

    static func hasChanged(by result: Result<CodexWorn, Error>) -> Bool {
        guard case .success(.worn) = result else { return false }

        return true
    }

    static func getTitle(of error: Error) -> String {
        hasChanged(after: error) ? "The hat is on, but Hats could not save that" : "Could not put that hat on"
    }

    static func hasChanged(after error: Error) -> Bool { error is WornButNotSaved }

    static func isWorn(after result: Result<Bool, Error>) -> Bool {
        guard case .failure(let error) = result else { return true }

        return hasChanged(after: error)
    }

    static func wornLine(_ hat: Account, from: From) -> [String: String] {
        [
            "from": from.rawValue,
            "hat": String(hat.id.prefix(8)),
            "onVacation": String(hat.vacationSince != nil),
            "tool": toolName(hat.wornTool),
        ]
    }

    static func declinedLine(_ hat: Account) -> [String: String] {
        [
            "hat": String(hat.id.prefix(8)),
            "reason": "onVacation",
            "tool": toolName(hat.wornTool),
        ]
    }

    static func toolName(_ tool: Tool) -> String {
        switch tool {
        case .claudeCode: return "claude"
        case .codex: return "codex"
        }
    }
}

struct HatClicked {
    let id: String
    let vacationSince: Date?

    init(_ hat: Account) { (id, vacationSince) = (hat.id, hat.vacationSince) }

    func requireStillReady(among hats: [Account]) throws {
        guard let now = hats.first(where: { $0.id == id }) else { throw SwitchError.unknownAccount(id) }
        guard now.vacationSince == nil || now.vacationSince == vacationSince else {
            throw HatChangedMeanwhile(hat: now.display, what: "was put on vacation")
        }
        guard now.isSwitchable else {
            throw HatChangedMeanwhile(hat: now.display, what: "stopped being ready to put on")
        }
    }
}

struct HatChangedMeanwhile: LocalizedError {
    let hat: String
    let what: String

    var errorDescription: String? {
        "\(hat) \(what) while Hats checked the logins. Nothing was changed. Look at its row, then try again."
    }
}

struct HandWearFlow {
    let hat: (String) -> Account?
    let worn: (Tool) -> String?
    let shownIn: () -> CLIConfiguration?
    let settle: (@escaping () -> Void) -> Void
    let confirm: (Account) -> Bool
    let leave: (Account, HandWear.Asked, @escaping (HandWear.Asked) -> Void) -> Void
    let put: (Account, HandWear.Asked, @escaping (Bool) -> Void) -> Void
    let redraw: () -> Void
    let journaling: (String, [String: String]) -> Void
    let noteTheClick: (Account) -> Void
    let keepOn: (Account) -> Void

    func click(_ id: String) {
        guard let clicked = hat(id) else { return redraw() }
        noteTheClick(clicked)
        let shown = shownIn()
        guard HandWear.shouldAsk(clicked, from: .menu) else {
            return wear(clicked, from: .menu, asked: .init(over: nil, shownIn: shown, isAnswered: false))
        }
        let asked = sighting(of: clicked)
        settle {
            guard confirm(clicked) else {
                journaling("wear.declined", HandWear.declinedLine(clicked))
                return redraw()
            }
            guard let now = hat(id), now.isSwitchable, !HandWear.isStale(asked: asked, now: sighting(of: now)) else {
                return redraw()
            }
            wear(now, from: .menu, asked: .init(over: asked.worn, shownIn: shown, isAnswered: false))
        }
    }

    func wear(_ id: String, from: HandWear.From) {
        guard let chosen = hat(id) else { return redraw() }
        noteTheClick(chosen)
        wear(chosen, from: from, asked: .init(over: nil, shownIn: shownIn(), isAnswered: false))
    }

    private func wear(_ chosen: Account, from: HandWear.From, asked: HandWear.Asked) {
        guard chosen.isSwitchable else { return redraw() }
        leave(chosen, asked) { asked in
            put(chosen, asked) { hasChanged in
                guard hasChanged else { return }
                journaling("wear.byHand", HandWear.wornLine(chosen, from: from))
                keepOn(chosen)
            }
        }
    }

    private func sighting(of hat: Account) -> HandWear.Sighting {
        HandWear.Sighting(worn: worn(hat.wornTool), vacationSince: hat.vacationSince)
    }
}
