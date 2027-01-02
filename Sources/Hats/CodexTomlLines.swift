import Foundation

struct CodexTomlStatement: Equatable {
    let keys: [String]
    let value: String?
}

struct CodexTomlTopLine: Equatable {
    let line: Int
    let keys: [String]
    let rest: String
}

struct CodexTomlTop: Equatable {
    var statements: [CodexTomlTopLine] = []
    var header: Int?
    var hasAMultiLineValue = false
}

struct CodexTomlLines {
    static let bareKey = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789_-")

    private(set) var depth = 0
    private var string: CodexTomlString?
    private var keys: [String]?
    private var value: String?
    private var isReadingValue = false

    var isInsideAValue: Bool { depth > 0 || string != nil }

    static func isAHeader(_ line: String) -> Bool {
        Substring(line).unicodeScalars.drop(while: CodexTomlString.isBlank).first == "["
    }

    static func findKey(_ text: CodexTomlText) -> (keys: [String], rest: CodexTomlText)? {
        var keys: [String] = []
        var rest = text
        while let part = findKeyPart(rest.drop(while: CodexTomlString.isBlank)) {
            keys.append(part.key)
            rest = part.rest.drop(while: CodexTomlString.isBlank)
            guard rest.first == "." else { return (keys, rest) }
            rest = rest.dropFirst()
        }

        return nil
    }

    static func findKeyPart(_ text: CodexTomlText) -> (key: String, rest: CodexTomlText)? {
        let bare = text.prefix(while: bareKey.contains)
        if !bare.isEmpty { return (String(Substring(bare)), text.dropFirst(bare.count)) }
        guard
            var opened = CodexTomlString.createOpening(text),
            !opened.string.isMultiLine,
            let rest = opened.string.findRestAfterClosing(in: opened.rest),
            let key = opened.string.decoded
        else {
            return nil
        }

        return (key, rest)
    }

    static func findTop(in text: String) -> CodexTomlTop {
        var top = CodexTomlTop()
        var scanner = CodexTomlLines()
        for (index, raw) in text.components(separatedBy: "\n").enumerated() {
            let line = raw.hasSuffix("\r") ? String(raw.dropLast()) : raw
            let isOutside = !scanner.isInsideAValue
            if isOutside, isAHeader(line) {
                top.header = index
                return top
            }
            let key = isOutside ? findKey(Substring(line).unicodeScalars) : nil
            _ = scanner.read(line)
            if scanner.isInsideAValue { top.hasAMultiLineValue = true }
            guard let key, key.rest.first == "=" else { continue }
            let rest = String(Substring(key.rest.dropFirst()))
            top.statements.append(CodexTomlTopLine(
                line: index,
                keys: key.keys,
                rest: rest
            ))
        }

        return top
    }

    static func getValueWithoutComment(_ value: String) -> String {
        var rest = Substring(value).unicodeScalars
        var kept = String.UnicodeScalarView()
        while let next = rest.first, next != "#" {
            guard var opened = CodexTomlString.createOpening(rest) else {
                kept.append(next)
                rest = rest.dropFirst()
                continue
            }
            guard let after = opened.string.findRestAfterClosing(in: opened.rest) else { return value }
            kept.append(contentsOf: rest[..<after.startIndex])
            rest = after
        }

        return String(kept).trimmingCharacters(in: .whitespaces)
    }

    mutating func read(_ line: String) -> CodexTomlStatement? {
        let text = Substring(line).unicodeScalars
        guard !isInsideAValue else { return findStatement(after: text) }
        guard let key = Self.findKey(text), key.rest.first == "=" else {
            keys = nil
            return findStatement(after: text)
        }
        let rest = key.rest.dropFirst().drop(while: CodexTomlString.isBlank)
        keys = key.keys
        value = nil
        isReadingValue = rest.first == "\"" || rest.first == "'"

        return findStatement(after: rest)
    }

    private mutating func findStatement(after text: CodexTomlText) -> CodexTomlStatement? {
        var rest = text
        while let next = rest.first {
            if string != nil {
                guard let after = string?.findRestAfterClosing(in: rest) else { break }
                if isReadingValue { value = string?.decoded }
                isReadingValue = false
                string = nil
                rest = after
                continue
            }
            if next == "#" { break }
            if let opened = CodexTomlString.createOpening(rest) {
                string = opened.string
                rest = opened.rest
                continue
            }
            if next == "[" || next == "{" { depth += 1 }
            if next == "]" || next == "}" { depth = max(0, depth - 1) }
            rest = rest.dropFirst()
        }
        string?.endLine()
        if string?.isMultiLine == false { string = nil }
        guard !isInsideAValue, let keys else { return nil }
        self.keys = nil

        return CodexTomlStatement(keys: keys, value: value)
    }
}
