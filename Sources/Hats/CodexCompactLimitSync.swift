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
    private let whenOverridesChange: () -> Void
    private(set) var overrides: [CodexCompactOverride] = []

    init(
        config: URL = CodexHome.real.config,
        log: @escaping Log = Journal.log,
        now: @escaping () -> Date = Date.init,
        inTheBackground: @escaping Run = { projectsQueue.async(execute: $0) },
        onMain: @escaping Run = { DispatchQueue.main.async(execute: $0) },
        whenOverridesChange: @escaping () -> Void
    ) {
        self.config = Self.createFile(config, isAProfile: false)
        self.log = log
        self.now = now
        self.inTheBackground = inTheBackground
        self.onMain = onMain
        self.whenOverridesChange = whenOverridesChange
    }

    static func createFile(_ url: URL, isAProfile: Bool) -> CodexConfigFile {
        var file = CodexConfigFile(url: url)
        file.journalName = "codexCompact.config"
        file.mayFollowALink = !isAProfile

        return file
    }

    func sync(savePercent: Int?, window: Int) {
        let at = now()
        let look = CodexCompactLook(savePercent: savePercent, window: window)
        if isTooSoon(look, at: at) { return }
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
                to: Self.createFile(profile, isAProfile: true),
                name: profile.lastPathComponent,
                look: look
            )
        }
        lookAtTheProjects()
    }

    private func isTooSoon(_ look: CodexCompactLook, at: Date) -> Bool {
        let since = at.timeIntervalSince(lastLookAt)

        return lastLook == look
            && since >= 0
            && since < Self.lookEvery
    }

    private func lookAtTheProjects() {
        guard !isLookingAtTheProjects, let path = try? config.target() else { return }
        let text: String?
        do {
            text = try config.read(path)
        } catch {
            return
        }
        isLookingAtTheProjects = true
        let auth = CodexHome(url: config.url.deletingLastPathComponent()).auth
        inTheBackground { [weak self] in
            let found = text.map {
                CodexTrustedProjects.findOverrides(
                    mainConfig: path,
                    auth: auth,
                    mainText: $0
                )
            } ?? []
            self?.onMain { [weak self] in self?.show(found) }
        }
    }

    private func show(_ found: [CodexCompactOverride]) {
        isLookingAtTheProjects = false
        guard found != overrides else { return }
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
        whenOverridesChange()
    }

    func hasCodexHome() -> Bool {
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
