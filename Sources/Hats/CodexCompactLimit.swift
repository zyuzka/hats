import Foundation

struct CodexCompactAdoption: Equatable {
    let key: String
    let from: String
}

struct CodexCompactEdit: Equatable {
    let edit: CodexConfigEdit
    let adopted: [CodexCompactAdoption]
    let hasRemovedOurs: Bool
}

enum CodexCompactLimit {
    static let mark = "# set by Hats"
    static let defaultWindow = 1_000_000
    static let windowRange = 100_000...10_000_000
    static let usablePercent = 95
    static let lowestSaveTokens = 40_000

    static let window = createKey("model_context_window")
    static let percent = createKey("model_post_turn_compact_threshold_percent")
    static let oldLimit = createKey("model_auto_compact_token_limit")
    static let keys = [
        window,
        percent,
        oldLimit,
    ]

    static func createKey(_ name: String) -> CodexConfigKey {
        CodexConfigKey(
            name: name,
            value: { $0.trimmingCharacters(in: .whitespaces) },
            line: { "\(name) = \($0)" }
        )
    }

    static func getSaveTokens(window: Int, savePercent: Int) -> Int {
        (window * usablePercent / 100 * savePercent + 99) / 100
    }

    static func isTooSmall(window: Int, savePercent: Int) -> Bool {
        getSaveTokens(window: window, savePercent: savePercent) <= lowestSaveTokens
    }

    static func value(_ number: Int) -> String { "\(number) \(mark)" }

    static func isOurs(_ value: String) -> Bool {
        guard let markAt = value.range(of: "#") else { return false }
        let number = value[..<markAt.lowerBound].trimmingCharacters(in: .whitespaces)
        let comment = value[markAt.upperBound...].trimmingCharacters(in: .whitespaces)

        return !number.isEmpty && number.allSatisfy(\.isASCIIDigit) && "# \(comment)" == mark
    }

    static func getEdit(
        _ text: String?,
        window: Int,
        savePercent: Int?,
        mayCreate: Bool
    ) -> CodexCompactEdit {
        guard let text = text ?? (mayCreate ? "" : nil) else {
            return CodexCompactEdit(
                edit: .unchanged,
                adopted: [],
                hasRemovedOurs: false
            )
        }
        guard !CodexTomlLines.findTop(in: text).hasAMultiLineValue else {
            return CodexCompactEdit(
                edit: .unsupported,
                adopted: [],
                hasRemovedOurs: false
            )
        }
        var lines = CodexCompactLines(text: text)
        lines.set(Self.window, to: window)
        if let savePercent, !isTooSmall(window: window, savePercent: savePercent) {
            lines.set(percent, to: savePercent)
            lines.remove(oldLimit, isAdopting: true)
        } else {
            lines.remove(percent, isAdopting: false)
            lines.remove(oldLimit, isAdopting: false)
        }
        let edit: CodexConfigEdit = lines.text == text ? .unchanged : .changed(lines.text)

        return CodexCompactEdit(
            edit: edit,
            adopted: lines.adopted,
            hasRemovedOurs: lines.hasRemovedOurs
        )
    }
}

private struct CodexCompactLines {
    var text: String
    var adopted: [CodexCompactAdoption] = []
    var hasRemovedOurs = false

    mutating func set(_ key: CodexConfigKey, to number: Int) {
        if let found = CodexConfigText.find(in: text, key: key) { noteAdoption(of: key, found: found) }
        let edit = CodexConfigText.createSetting(
            CodexCompactLimit.value(number),
            in: text,
            key: key
        ) { _ in true }
        if case .changed(let next) = edit { text = next }
    }

    mutating func remove(_ key: CodexConfigKey, isAdopting: Bool) {
        guard let found = CodexConfigText.find(in: text, key: key) else { return }
        let isForeign = !CodexCompactLimit.isOurs(found.value ?? "")
        if isForeign {
            guard isAdopting else { return }
            noteAdoption(of: key, found: found)
        }
        let edit = CodexConfigText.createRemoval(
            in: text,
            key: key,
            isOurs: { _ in true },
            mayEmpty: false
        )
        guard case .changed(let next) = edit else { return }
        text = next
        if !isForeign { hasRemovedOurs = true }
    }

    private mutating func noteAdoption(of key: CodexConfigKey, found: CodexConfigText.Found) {
        let value = found.value ?? "unreadable"
        guard !CodexCompactLimit.isOurs(value) else { return }
        adopted.append(CodexCompactAdoption(key: key.name, from: CodexTomlLines.getValueWithoutComment(value)))
    }
}

extension Character {
    var isASCIIDigit: Bool { isASCII && isNumber }
}
