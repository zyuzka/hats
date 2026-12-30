import AppKit

extension RunningCopy {
    static func claimOrQuit() -> RunningCopy? {
        switch claim(StateDirectory.url) {
        case .only(let copy): return copy
        case .unknown(let reason):
            Journal.log("launch.otherCopyUnknown", ["reason": reason])
            return nil
        case .another:
            Journal.log("launch.anotherCopyRuns", ["bundle": Bundle.main.bundleURL.lastPathComponent])
            HatDialogs.sayAnotherCopyRuns()
            exit(0)
        }
    }
}

extension HatDialogs {
    static func sayAnotherCopyRuns() {
        _ = PromptWindow.ask(HatsCopy.anotherCopyRuns, keys: .enterPicksTheFirst)
    }
}

extension HatsCopy {
    static let anotherCopyRuns = HatPrompt(
        title: "Hats is already running",
        text: "Two copies of Hats would overwrite each other's list of hats, and a stored login could be lost. "
            + "This copy changed nothing and closes now. To use this one, quit the other copy first.",
        buttons: ["Close"]
    )
}
