import Foundation

struct CodexPluginTarget: Equatable {
    let cli: String
    let codexHome: String
    let environment: [String: String]
    var hung: SkippedCopy?

    func createLine(_ arguments: [String], seconds: TimeInterval) -> PluginCommandLine {
        PluginCommandLine(
            executable: cli,
            arguments: arguments,
            environment: environment,
            seconds: seconds
        )
    }
}

enum CodexPluginTargets {
    static let fallbackShell = "/bin/zsh"
    static let shellSeconds: TimeInterval = 10
    static let versionSeconds: TimeInterval = 10
    static let pathMarker = "__HATS_PATH__"
    static let printPath = "printf '\\n\(pathMarker)%s' \"$PATH\""

    static func getKnownFolders(home: String) -> [String] {
        [
            "/opt/homebrew/bin",
            "/usr/local/bin",
            home + "/.local/bin",
        ]
    }

    static func find(in world: PluginWorld, notes: SkippedCopyNotes = .codex) -> CodexPluginTarget? {
        let known = findTargets(
            in: getKnownFolders(home: world.home()),
            path: world.ownEnvironment()["PATH"],
            world: world
        )
        var look = CodexLook()
        defer { look.write(to: notes) }
        if let answering = look.findAnswering(known, in: world) { return answering }
        guard let shellPath = findLoginShellPath(in: world) else { return look.findFallback(among: known) }
        let onShellPath = findTargets(in: getFolders(shellPath), path: shellPath, world: world)

        return look.findAnswering(onShellPath, in: world) ?? look.findFallback(among: known + onShellPath)
    }

    static func findTargets(
        in folders: [String],
        path: String?,
        world: PluginWorld
    ) -> [CodexPluginTarget] {
        folders
            .map { $0 + "/codex" }
            .filter(world.isExecutableFile)
            .map { cli in
                createTarget(
                    cli: cli,
                    path: path,
                    world: world
                )
            }
    }

    static func getFolders(_ path: String) -> [String] {
        path.split(separator: ":").filter { $0.hasPrefix("/") }.map(String.init)
    }

    static func findLoginShellPath(in world: PluginWorld) -> String? {
        let named = world.ownEnvironment()["SHELL"] ?? ""
        let shell = named.hasPrefix("/") ? named : fallbackShell
        let outcome = world.run(PluginCommandLine(
            executable: shell,
            arguments: [
                "-lc",
                printPath,
            ],
            environment: world.ownEnvironment(),
            seconds: shellSeconds
        ))
        guard outcome.end == .exited(0), let text = outcome.stdoutText else { return nil }

        return getPath(fromShellOutput: text)
    }

    static func getPath(fromShellOutput text: String) -> String? {
        guard let marker = text.range(of: pathMarker, options: .backwards) else { return nil }
        let printed = text[marker.upperBound...].trimmingCharacters(in: .whitespacesAndNewlines)
        let folders = !printed.contains(":") && printed.contains(" ")
            ? printed.split(separator: " ").map(String.init)
            : [printed]
        let path = folders.joined(separator: ":")

        return path.isEmpty ? nil : path
    }

    static func createTarget(cli: String, path: String?, world: PluginWorld) -> CodexPluginTarget {
        let folder = URL(fileURLWithPath: cli).deletingLastPathComponent().path
        let codexHome = CodexHome.location(environment: world.ownEnvironment(), home: world.home()).path
        var environment = world.ownEnvironment()
        let rest = (path ?? "").split(separator: ":").map(String.init)
        environment["PATH"] = (rest.contains(folder) ? rest : [folder] + rest).joined(separator: ":")
        environment["CODEX_HOME"] = codexHome

        return CodexPluginTarget(cli: cli, codexHome: codexHome, environment: environment)
    }
}
