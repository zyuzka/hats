import Foundation

enum GatewayCheckFile {
    static let name = "gateway-check.sh"

    static var url: URL { StateDirectory.current.appendingPathComponent(name) }

    static func sync(
        isServing: Bool,
        keepsSessions: Bool,
        at url: URL = url,
        check: GatewayCheck = .ofThisLaunch
    ) -> String? {
        do {
            guard isServing else {
                try remove(check, at: url)
                return nil
            }
            try write(check.getScript(keepsSessions: keepsSessions), to: url)
            return nil
        } catch {
            try? remove(check, at: url)
            return error.localizedDescription
        }
    }

    static func write(_ script: String, to url: URL) throws {
        let files = FileManager.default
        if files.contents(atPath: url.path) == Data(script.utf8), isPrivate(url) { return }
        try files.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let fresh = url.appendingPathExtension(UUID().uuidString)
        guard files.createFile(
            atPath: fresh.path,
            contents: Data(script.utf8),
            attributes: [.posixPermissions: 0o600]
        ) else { throw CocoaError(.fileWriteUnknown) }
        do {
            try CodexHome.systemRename(fresh, url)
        } catch {
            unlink(fresh.path)
            throw error
        }
    }

    private static func isPrivate(_ url: URL) -> Bool {
        let facts = try? FileManager.default.attributesOfItem(atPath: url.path)

        return facts?[.type] as? FileAttributeType == .typeRegular && facts?[.posixPermissions] as? Int == 0o600
    }

    static func remove(_ check: GatewayCheck, at url: URL) throws {
        let held = FileManager.default.contents(atPath: url.path)
        guard held?.starts(with: Data(check.firstLine.utf8)) == true else { return }
        try FileManager.default.removeItem(at: url)
    }

    static func getShellPath(of path: String = url.path, home: String = NSHomeDirectory()) -> String {
        let isUnderHome = path.hasPrefix(home + "/")
        let rest = isUnderHome ? String(path.dropFirst(home.count)) : path

        return (isUnderHome ? "~" : "") + rest.map { isPlain($0) ? String($0) : "\\" + String($0) }.joined()
    }

    private static func isPlain(_ character: Character) -> Bool {
        let isWord = character.isLetter || character.isNumber

        return character.isASCII && (isWord || "/._-".contains(character))
    }
}
