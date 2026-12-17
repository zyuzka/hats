import Foundation

struct CodexCompactLook: Equatable {
    let savePercent: Int?
    let window: Int
}

final class CodexCompactLimitSync {
    static let lookEvery: TimeInterval = 10

    typealias Log = (String, [String: String]) -> Void

    private let config: CodexConfigFile
    private let log: Log
    private let now: () -> Date
    private var lastLook: CodexCompactLook?
    private var lastLookAt = Date.distantPast
    private var lastProblem = NoteOnChange()

    init(
        config: URL = CodexHome.real.config,
        log: @escaping Log = Journal.log,
        now: @escaping () -> Date = Date.init
    ) {
        var file = CodexConfigFile(url: config)
        file.journalName = "codexCompact.config"
        self.config = file
        self.log = log
        self.now = now
    }

    func sync(savePercent: Int?, window: Int) {
        let at = now()
        let look = CodexCompactLook(savePercent: savePercent, window: window)
        if lastLook == look, at.timeIntervalSince(lastLookAt) < Self.lookEvery { return }
        lastLook = look
        lastLookAt = at
        var made: CodexCompactEdit?
        do {
            let outcome = try config.apply { text in
                let edit = CodexCompactLimit.getEdit(
                    text,
                    window: window,
                    savePercent: savePercent,
                    mayCreate: text != nil || hasCodexHome()
                )
                made = edit
                return edit.edit
            }
            report(
                outcome,
                made,
                savePercent: savePercent,
                window: window
            )
        } catch {
            guard lastProblem.shouldWrite("failed \(error.localizedDescription)") else { return }
            log("codexCompact.failed", ["reason": error.localizedDescription])
        }
    }

    private func hasCodexHome() -> Bool {
        var isFolder: ObjCBool = false
        let path = config.url.deletingLastPathComponent().path

        return FileManager.default.fileExists(atPath: path, isDirectory: &isFolder) && isFolder.boolValue
    }

    private func report(
        _ outcome: CodexConfigOutcome,
        _ made: CodexCompactEdit?,
        savePercent: Int?,
        window: Int
    ) {
        let details = [
            "window": String(window),
            "savePercent": savePercent.map(String.init) ?? "off",
        ]
        switch outcome {
        case .written:
            lastProblem.clear()
            for adoption in made?.adopted ?? [] {
                log(
                    "codexCompact.adopted",
                    [
                        "key": adoption.key,
                        "from": adoption.from,
                    ]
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
            lastProblem.clear()
        case .unsupported:
            guard lastProblem.shouldWrite("unsupported") else { return }
            log("codexCompact.unsupported", details)
        }
    }

    private func getRemovalReason(savePercent: Int?, window: Int) -> [String: String]? {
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
