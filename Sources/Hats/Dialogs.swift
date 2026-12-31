import AppKit

struct NewHat {
    let name: String?
    let email: String
    let browser: BrowserChoice
    var tool: Tool = .claudeCode
}

enum HatDialogs {
    static func hasConfirmedRemoval(of hat: Account) -> Bool {
        PromptWindow.ask(HatPrompt(
            title: "Remove \(hat.title)?",
            text: "Its stored login is deleted from this Mac. You can add the hat again later.",
            buttons: ["Remove", "Cancel"]
        ), keys: .enterPicksTheFirst) == 0
    }

    static let wearingOnVacationKeys = PromptKeys.enterCancels

    static func hasConfirmedWearingOnVacation(_ hat: Account) -> Bool {
        PromptWindow.ask(HatsCopy.wearingOnVacation(hat), keys: wearingOnVacationKeys) == 0
    }

    static let replacingTheLoginKeys = PromptKeys.enterCancels

    static func hasConfirmedReplacing(_ found: LoginOfAnotherOwner) -> Bool {
        PromptWindow.ask(HatsCopy.replacingTheLogin(found), keys: replacingTheLoginKeys) == 0
    }

    static func hasConfirmedLoginAnyway(for hat: Account) -> Bool {
        PromptWindow.ask(HatPrompt(
            title: HatsCopy.loginAnywayTitle(for: hat),
            text: HatsCopy.loginAnywayText(for: hat),
            buttons: [HatsCopy.loginAnywayButton(for: hat), "Cancel"]
        ), keys: .enterPicksTheFirst) == 0
    }

    static func hasConfirmedQuit(cost: String) -> Bool {
        PromptWindow.ask(HatPrompt(
            title: "Quit Hats?",
            text: cost,
            buttons: ["Quit", "Cancel"]
        ), keys: .enterPicksTheFirst) == 0
    }

    static func hasConfirmedStoppingTheGateway(cost: String) -> Bool {
        PromptWindow.ask(HatPrompt(
            title: "Turn the gateway off?",
            text: cost,
            buttons: ["Turn it off", "Cancel"]
        ), keys: .enterPicksTheFirst) == 0
    }

    static func hasConfirmedRestartingTheGateway(cost: String) -> Bool {
        PromptWindow.ask(HatPrompt(
            title: "Restart the gateway?",
            text: cost,
            buttons: ["Restart it", "Cancel"]
        ), keys: .enterPicksTheFirst) == 0
    }

    static func hasConfirmedInstallingTheUpdate(cost: String) -> Bool {
        PromptWindow.ask(HatPrompt(
            title: "Install the update now?",
            text: cost,
            buttons: ["Install", "Later"]
        ), keys: .enterPicksTheFirst) == 0
    }

    static func ask(_ question: SignInInFlightQuestion) -> SignInInFlightChoice {
        question.getChoice(PromptWindow.ask(HatPrompt(
            title: question.title,
            text: question.text,
            buttons: question.buttons
        ), keys: .enterPicksTheFirst))
    }

    static func inform(_ title: String, _ text: String) {
        _ = PromptWindow.ask(HatPrompt(title: title, text: text, buttons: ["OK"]), keys: .enterPicksTheFirst)
    }

    static func present(_ error: Error, title: String = "Could not put that hat on") {
        _ = PromptWindow.ask(HatPrompt(
            title: title,
            text: error.localizedDescription,
            buttons: ["OK"]
        ), keys: .enterPicksTheFirst)
    }

}
