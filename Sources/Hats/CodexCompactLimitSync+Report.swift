import Foundation

extension CodexCompactLimitSync {
    func getProfileDetails(_ name: String?) -> [String: String] {
        guard let name else { return [:] }

        return [
            "profile": name,
        ]
    }

    func report(
        _ outcome: CodexConfigOutcome,
        _ made: CodexCompactEdit?,
        name: String?,
        look: CodexCompactLook
    ) {
        let savePercent = look.savePercent
        let window = look.window
        let profile = getProfileDetails(name)
        let details = profile.merging(
            [
                "window": String(window),
                "savePercent": savePercent.map(String.init) ?? "off",
            ]
        ) { _, new in new }
        switch outcome {
        case .written:
            clearTheProblem(of: name)
            for adoption in made?.adopted ?? [] {
                log(
                    "codexCompact.adopted",
                    profile.merging(
                        [
                            "key": adoption.key,
                            "from": adoption.from,
                        ]
                    ) { _, new in new }
                )
            }
            guard
                made?.hasRemovedOurs == true,
                let reason = getRemovalReason(savePercent: savePercent, window: window)
            else {
                return log("codexCompact.written", details)
            }
            log("codexCompact.removed", details.merging(reason) { _, new in new })
        case .unchanged, .removed, .foreign:
            clearTheProblem(of: name)
        case .unsupported:
            guard shouldWrite("unsupported", name: name) else { return }
            log("codexCompact.unsupported", details)
        }
    }

    func getRemovalReason(savePercent: Int?, window: Int) -> [String: String]? {
        guard let savePercent else {
            return [
                "reason": "saveOff",
            ]
        }
        guard CodexCompactLimit.isTooSmall(window: window, savePercent: savePercent) else { return nil }

        return [
            "reason": "smallWindow",
            "tokens": String(CodexCompactLimit.getSaveTokens(window: window, savePercent: savePercent)),
        ]
    }
}
