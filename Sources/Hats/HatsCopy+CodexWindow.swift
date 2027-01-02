import Foundation

extension HatsCopy {
    static let codexWindowLabel = "Codex window"
    private static let codexOwnLimit = "Codex compacts at its own limit, 90% of the running model's window. "
    private static let codexWindowForEveryModel =
        "The window counts for every model, up to that model's own largest window. "
    private static let codexNewValueScope = "A new value reaches only threads started after it."

    static func getCodexWindowNote(savePercent: Int?, window: Int) -> String {
        guard let savePercent else {
            return "With “Save a resume note at” off, " + codexOwnLimit + codexWindowForEveryModel + codexNewValueScope
        }
        guard !CodexCompactLimit.isTooSmall(window: window, savePercent: savePercent) else {
            let tokens = CodexCompactLimit.getSaveTokens(window: window, savePercent: savePercent)
            return "With this window and “Save a resume note at \(savePercent)%”, the save point is \(tokens) tokens, "
                + "not above \(CodexCompactLimit.lowestSaveTokens), so Hats writes no percent line. "
                + codexOwnLimit + codexNewValueScope
        }

        return "Codex compacts after a turn at \(savePercent)% of the running model's usable window. "
            + "Inside a long turn it compacts at its own limit, 90% of that model's window. "
            + codexWindowForEveryModel + codexNewValueScope
    }

    static func getCodexPercentWarning(savePercent: Int?, window: Int) -> String? {
        guard let savePercent, CodexCompactLimit.isTooSmall(window: window, savePercent: savePercent) else { return nil }
        let tokens = CodexCompactLimit.getSaveTokens(window: window, savePercent: savePercent)

        return "Codex compacts at its own limit, not at \(savePercent)%: \(tokens) tokens is too low for it."
    }

    static let codexOverridesShown = 3

    static func getCodexWindowOverrideWarning(_ overrides: [CodexCompactOverride]) -> String? {
        guard !overrides.isEmpty else { return nil }
        var files = overrides
            .prefix(codexOverridesShown)
            .map { "\($0.file) sets \($0.keys.joined(separator: ", "))" }
            .joined(separator: "; ")
        if overrides.count > codexOverridesShown { files += ", and \(overrides.count - codexOverridesShown) more" }
        let keys = Set(overrides.flatMap(\.keys))
        var kinds = ""
        if keys.contains(CodexCompactLimit.window.name) || keys.contains(CodexCompactLimit.percent.name) {
            kinds += "A window or percent line there replaces the one Hats writes. "
        }
        if keys.contains(CodexCompactLimit.oldLimit.name) {
            kinds += "A \(CodexCompactLimit.oldLimit.name) line there makes Codex compact at that number "
                + "of tokens inside a turn. "
        }

        return "In a trusted project Codex reads its own .codex/config.toml over the lines Hats writes: \(files). "
            + kinds + "Hats does not change project files; remove these lines there."
    }
}
