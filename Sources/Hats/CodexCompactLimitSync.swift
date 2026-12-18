import Foundation

struct CodexCompactLook: Equatable {
    let savePercent: Int?
    let window: Int
}

final class CodexCompactLimitSync {
    static let lookEvery: TimeInterval = 10

    typealias Log = (String, [String: String]) -> Void
    typealias Run = (@escaping () -> Void) -> Void

    static let projectsQueue = DispatchQueue(label: "hats.codex-projects", qos: .utility)

    private let config: CodexConfigFile
    let log: Log
    private let now: () -> Date
    private var lastLook: CodexCompactLook?
    private var lastLookAt = Date.distantPast
    private var lastProblems: [String: NoteOnChange] = [:]
    private let inTheBackground: Run
    private let onMain: Run
    private var isLookingAtTheProjects = false
    private(set) var overrides: [CodexCompactOverride] = []

    init(
        config: URL = CodexHome.real.config,
        log: @escaping Log = Journal.log,
        now: @escaping () -> Date = Date.init,
        inTheBackground: @escaping Run = { projectsQueue.async(execute: $0) },
        onMain: @escaping Run = { DispatchQueue.main.async(execute: $0) }
    ) {
        self.config = Self.createFile(config)
        self.log = log
        self.now = now
        self.inTheBackground = inTheBackground
        self.onMain = onMain
    }

    static func createFile(_ url: URL) -> CodexConfigFile {
        var file = CodexConfigFile(url: url)
        file.journalName = "codexCompact.config"

        return file
    }

    func sync(savePercent: Int?, window: Int) {
        let at = now()
        let look = CodexCompactLook(savePercent: savePercent, window: window)
        if lastLook == look, at.timeIntervalSince(lastLookAt) < Self.lookEvery { return }
        lastLook = look
        lastLookAt = at
        apply(
            to: config,
            name: nil,
            look: look
        )
        let profiles = CodexHome.findProfiles(in: config.url.deletingLastPathComponent())
        let names = Set(profiles.map(\.lastPathComponent))
        lastProblems = lastProblems.filter { $0.key.isEmpty || names.contains($0.key) }
        for profile in profiles {
            apply(
                to: Self.createFile(profile),
                name: profile.lastPathComponent,
                look: look
            )
        }
        lookAtTheProjects()
    }

    private func apply(
        to file: CodexConfigFile,
        name: String?,
        look: CodexCompactLook
    ) {
        var made: CodexCompactEdit?
        do {
            let outcome = try file.apply { text in
                let edit = CodexCompactLimit.getEdit(
                    text,
                    window: look.window,
                    savePercent: look.savePercent,
                    mayCreate: name == nil && hasCodexHome()
                )
                made = edit
                return edit.edit
            }
            report(
                outcome,
                made,
                name: name,
                look: look
            )
        } catch {
            guard shouldWrite("failed \(error.localizedDescription)", name: name) else { return }
            let reason = [
                "reason": error.localizedDescription,
            ]
            log("codexCompact.failed", getProfileDetails(name).merging(reason) { _, new in new })
        }
    }

    private func lookAtTheProjects() {
        guard
            !isLookingAtTheProjects,
            let path = try? config.target(),
            let text = try? config.read(path)
        else {
            return
        }
        isLookingAtTheProjects = true
        inTheBackground { [weak self] in
            let found = CodexTrustedProjects.findOverrides(mainConfig: path, mainText: text)
            self?.onMain { [weak self] in self?.show(found) }
        }
    }

    private func show(_ found: [CodexCompactOverride]) {
        isLookingAtTheProjects = false
        for override in found where !overrides.contains(override) {
            log(
                "codexCompact.overridden",
                [
                    "file": override.file,
                    "keys": override.keys.joined(separator: ","),
                ]
            )
        }
        overrides = found
    }

    private func hasCodexHome() -> Bool {
        CodexHome.isAFolder(config.url.deletingLastPathComponent())
    }

    func shouldWrite(_ observation: String, name: String?) -> Bool {
        let key = name ?? ""
        var note = lastProblems[key] ?? NoteOnChange()
        let should = note.shouldWrite(observation)
        lastProblems[key] = note

        return should
    }

    func clearTheProblem(of name: String?) {
        lastProblems[name ?? ""]?.clear()
    }
}
