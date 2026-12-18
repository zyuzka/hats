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
    static let escapes: [Character: Character] = [
        "b": "\u{08}",
        "t": "\t",
        "n": "\n",
        "f": "\u{0C}",
        "r": "\r",
        "\"": "\"",
        "\\": "\\",
    ]

    static func findPaths(in text: String) -> [String] {
        var paths: [String] = []
        var current: String?
        var lines = CodexTomlLines()
        for raw in text.components(separatedBy: "\n") {
            let line = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            if !lines.isInsideAValue, CodexTomlLines.isAHeader(line) {
                current = findPath(header: line)
                continue
            }
            let wasInsideAValue = lines.isInsideAValue
            lines.findCode(line)
            guard let path = current, !wasInsideAValue, isTrusted(line) else { continue }
            paths.append(path)
            current = nil
        }

        return paths
    }

    static func findPath(header: String) -> String? {
        guard header.hasPrefix("["), !header.hasPrefix("[[") else { return nil }
        let opened = header.dropFirst().drop(while: \.isWhitespace)
        guard opened.hasPrefix(tableName) else { return nil }
        let named = opened.dropFirst(tableName.count).drop(while: \.isWhitespace)
        guard named.hasPrefix(".") else { return nil }
        let rest = named.dropFirst().drop(while: \.isWhitespace)
        guard let quote = rest.first, quote == "\"" || quote == "'" else { return nil }
        var path = ""
        var index = rest.index(after: rest.startIndex)
        while index < rest.endIndex, rest[index] != quote {
            guard quote == "\"", rest[index] == "\\" else {
                path.append(rest[index])
                index = rest.index(after: index)
                continue
            }
            guard let escape = findEscape(in: rest, at: index) else { return nil }
            path.append(escape.decoded)
            index = escape.next
        }
        guard index < rest.endIndex else { return nil }
        let tail = rest[rest.index(after: index)...].trimmingCharacters(in: .whitespaces)
        guard tail.hasPrefix("]") else { return nil }
        let after = tail.dropFirst().trimmingCharacters(in: .whitespaces)
        guard after.isEmpty || after.hasPrefix("#"), path.hasPrefix("/") else { return nil }

        return path
    }

    static func findEscape(
        in text: Substring,
        at slash: Substring.Index
    ) -> (decoded: Character, next: Substring.Index)? {
        let letter = text.index(after: slash)
        guard letter < text.endIndex else { return nil }
        let digits = text.index(after: letter)
        if let simple = escapes[text[letter]] { return (simple, digits) }
        let width = text[letter] == "u" ? 4 : 8
        guard
            text[letter] == "u" || text[letter] == "U",
            let end = text.index(
                digits,
                offsetBy: width,
                limitedBy: text.endIndex
            ),
            text[digits..<end].allSatisfy(\.isASCII),
            text[digits..<end].allSatisfy(\.isHexDigit),
            let code = UInt32(text[digits..<end], radix: 16),
            let scalar = Unicode.Scalar(code)
        else {
            return nil
        }

        return (Character(scalar), end)
    }

    static func isTrusted(_ line: String) -> Bool {
        guard let equals = line.firstIndex(of: "=") else { return false }
        let name = line[..<equals].trimmingCharacters(in: .whitespaces)
        guard
            [
                trustKey,
                "\"\(trustKey)\"",
                "'\(trustKey)'",
            ].contains(name)
        else {
            return false
        }

        return CodexConfigText.quoted(String(line[line.index(after: equals)...])) == trusted
    }

    static func findOverrides(mainConfig: URL, mainText: String) -> [CodexCompactOverride] {
        let main = mainConfig.resolvingSymlinksInPath().standardizedFileURL.path
        var overrides: [CodexCompactOverride] = []
        for path in findPaths(in: mainText) {
            let file = URL(fileURLWithPath: path).appendingPathComponent(ownConfig)
            guard file.resolvingSymlinksInPath().standardizedFileURL.path != main else { continue }
            guard let text = try? String(contentsOf: file, encoding: .utf8) else { continue }
            let keys = CodexCompactLimit.keys
                .filter { CodexConfigText.find(in: text, key: $0) != nil }
                .map(\.name)
            guard !keys.isEmpty, !overrides.contains(where: { $0.file == file.path }) else { continue }
            overrides.append(CodexCompactOverride(file: file.path, keys: keys))
        }

        return overrides
    }
}
