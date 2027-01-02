import Foundation
@testable import Hats

final class ClaudeCopyFiles {
    let folder: URL
    var paths: [String] = []
    var searches = 0
    var ownEnvironment: [String: String]?
    private(set) var journal: [(operation: String, details: [String: String])] = []

    init() throws {
        folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("hats-claude-copies-\(UUID().uuidString.prefix(8))")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    func removeAll() { try? FileManager.default.removeItem(at: folder) }

    @discardableResult
    func add(_ place: String, _ text: String) throws -> String {
        let url = folder.appendingPathComponent(place).appendingPathComponent("claude")
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try text.write(to: url, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
        if !paths.contains(url.path) { paths.append(url.path) }

        return url.path
    }

    @discardableResult
    func addLink(_ place: String, to path: String) throws -> String {
        let url = folder.appendingPathComponent(place).appendingPathComponent("claude")
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(atPath: url.path, withDestinationPath: path)
        paths.append(url.path)

        return url.path
    }

    func addTool(_ name: String, in place: String) throws {
        let url = folder.appendingPathComponent(place).appendingPathComponent(name)
        try "#!/bin/sh\nexec /bin/sh \"$@\"\n".write(to: url, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
    }

    static let stub = "Error: claude native binary not installed.\n"
    static let withoutInterpreter = "#!/usr/bin/env hats-no-such-interpreter\n"

    static func working(
        _ version: String,
        email: String = "a@b.com",
        status: String? = nil,
        login: String = "exit 0"
    ) -> String {
        let answer = "echo '{\"loggedIn\": true, \"email\": \"\(email)\"}'"
        return """
        #!/bin/sh
        case "$1 $2" in
          "--version ") echo "\(version) (Claude Code)" ;;
          "auth status") \(status ?? answer) ;;
          "auth login") \(login) ;;
        esac

        """
    }

    func createCopies(_ limits: ClaudeCopyLimits = ClaudeCopyLimits()) -> ClaudeCopies {
        var world = PluginWorld.real
        world.home = { [folder] in folder.path }
        if let ownEnvironment { world.ownEnvironment = { ownEnvironment } }
        world.installedCLIs = { [self] in
            searches += 1
            return InstalledCLI.createList(
                of: paths.filter(PluginFiles.isExecutableFile),
                isSameFile: PluginFiles.isSameFile
            )
        }

        return ClaudeCopies(world: world, limits: limits) { [self] in journal.append(($0, $1)) }
    }

    func getLines(_ operation: String) -> [[String: String]] {
        journal.filter { $0.operation == operation }.map(\.details)
    }
}
