import Foundation

enum GatewayCheckFile {
    static let name = "gateway-check.sh"

    static var url: URL { StateDirectory.url.appendingPathComponent(name) }

    static func sync(isServing: Bool, at url: URL = url, check: GatewayCheck = .ofThisLaunch) {
        do {
            if isServing { try write(check, to: url) } else { try remove(at: url) }
        } catch {
            Journal.log("gateway.checkFileFailed", [
                "serving": "\(isServing)",
                "reason": error.localizedDescription,
            ])
        }
    }

    static func write(_ check: GatewayCheck, to url: URL) throws {
        let files = FileManager.default
        if files.contents(atPath: url.path) == Data(check.script.utf8) { return }
        try files.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let fresh = url.appendingPathExtension(UUID().uuidString)
        guard files.createFile(
            atPath: fresh.path,
            contents: Data(check.script.utf8),
            attributes: [.posixPermissions: 0o600]
        ) else { throw CocoaError(.fileWriteUnknown) }
        do {
            try CodexHome.systemRename(fresh, url)
        } catch {
            unlink(fresh.path)
            throw error
        }
    }

    static func remove(at url: URL) throws {
        guard FileManager.default.fileExists(atPath: url.path) else { return }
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
