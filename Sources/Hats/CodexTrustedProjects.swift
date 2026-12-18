import Foundation

struct CodexCompactOverride: Equatable {
    let file: String
    let keys: [String]
}

enum CodexTrustedProjects {
    static let tableName = "projects"
    static let trustKey = "trust_level"
    static let trusted = "trusted"
    static let ownConfig = ".codex/config.toml"
    static let ownConfigLimit = 64 * 1024

    static func findPaths(in text: String) -> [String] {
        var paths: [String] = []
        var current: String?
        var lines = CodexTomlLines()
        for raw in text.components(separatedBy: "\n") {
            let line = raw.hasSuffix("\r") ? String(raw.dropLast()) : raw
            if !lines.isInsideAValue, CodexTomlLines.isAHeader(line) {
                current = findPath(header: line)
                continue
            }
            let statement = lines.read(line)
            guard let path = current, isTrusted(statement) else { continue }
            paths.append(path)
            current = nil
        }

        return paths
    }

    static func findPath(header: String) -> String? {
        let text = Substring(header).unicodeScalars.drop(while: CodexTomlString.isBlank)
        guard text.first == "[", text.dropFirst().first != "[" else { return nil }
        guard let key = CodexTomlLines.findKey(text.dropFirst()), key.rest.first == "]" else { return nil }
        let after = key.rest.dropFirst().drop(while: CodexTomlString.isBlank)
        guard after.isEmpty || after.first == "#" else { return nil }
        guard key.keys.count == 2, key.keys.first == tableName else { return nil }
        let path = key.keys[1]

        return path.hasPrefix("/") ? path : nil
    }

    static func isTrusted(_ statement: CodexTomlStatement?) -> Bool {
        guard let statement, statement.keys.count == 1 else { return false }

        return statement.keys.first == trustKey && statement.value == trusted
    }

    static func findOverrides(mainConfig: URL, mainText: String) -> [CodexCompactOverride] {
        let auth = CodexHome(url: mainConfig.deletingLastPathComponent()).auth
        let refused = Set([
            mainConfig,
            auth,
        ].map { $0.resolvingSymlinksInPath().standardizedFileURL.path })
        var overrides: [CodexCompactOverride] = []
        for path in findPaths(in: mainText) {
            let file = URL(fileURLWithPath: path).appendingPathComponent(ownConfig)
            guard !refused.contains(file.resolvingSymlinksInPath().standardizedFileURL.path) else { continue }
            guard let text = findText(at: file) else { continue }
            let found = findTopKeys(in: text)
            let keys = CodexCompactLimit.keys
                .map(\.name)
                .filter(found.contains)
            guard !keys.isEmpty, !overrides.contains(where: { $0.file == file.path }) else { continue }
            overrides.append(CodexCompactOverride(file: file.path, keys: keys))
        }

        return overrides
    }

    static func findTopKeys(in text: String) -> Set<String> {
        var keys: Set<String> = []
        var lines = CodexTomlLines()
        for raw in text.components(separatedBy: "\n") {
            let line = raw.hasSuffix("\r") ? String(raw.dropLast()) : raw
            if !lines.isInsideAValue, CodexTomlLines.isAHeader(line) { break }
            guard let statement = lines.read(line), statement.keys.count == 1 else { continue }
            keys.formUnion(statement.keys)
        }

        return keys
    }

    static func findText(at file: URL) -> String? {
        let target = file.resolvingSymlinksInPath()
        let keys: Set<URLResourceKey> = [
            .isRegularFileKey,
            .fileSizeKey,
        ]
        guard let values = try? target.resourceValues(forKeys: keys),
              values.isRegularFile == true,
              (values.fileSize ?? .max) <= ownConfigLimit,
              let handle = try? FileHandle(forReadingFrom: target)
        else { return nil }
        defer { try? handle.close() }
        let data = (try? handle.read(upToCount: ownConfigLimit + 1)) ?? Data()
        guard data.count <= ownConfigLimit else { return nil }

        return String(data: data, encoding: .utf8)
    }
}
