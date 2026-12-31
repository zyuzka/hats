import Foundation

enum JournalPrivacy {
    static let hidden = "hidden"

    private static let at = #"(?:@|%(?:25)*40)"#
    private static let picture = #"[1-9]x\.(?:png|jpe?g|gif|heic|tiff?|pdf|svg|webp|icns)(?![\p{L}\p{N}.-])"#
    private static let domain = #"[\p{L}\p{N}\p{M}-]+(?:\.[\p{L}\p{N}\p{M}-]+)*\.\p{L}[\p{L}\p{N}\p{M}-]*"#

    private static let name = #"(?<![^\s"])([^\s"]*+"[^"\r\n]+"|[^\s"]+)"#
    private static let address = createExpression(
        name + "(" + at + ")(?!" + picture + ")(?=(" + domain + "))"
    )
    private static let openingSigns: Set<Character> = ["'", "<", "(", "[", "{", ",", ";", ":"]
    private static let number = createExpression(
        #"(?<![0-9A-Fa-f])([0-9A-Fa-f]{8})-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{12}(?![0-9A-Fa-f])"#
    )
    private static let numberField = createExpression(#"(?<= (?:session|thread)=)([^\s()]{8})[^\s()]+"#)
    private static let organization = createExpression(
        #"(?<= tokenOrg=)(?!-(?: tokenSays=|$))(?:.*(?= tokenSays=)|.+)"#
    )
    private static let addressField = createExpression(
        "(?<= (?:" + addressFields.sorted().joined(separator: "|") + #")=).*?(?= [A-Za-z]+=|$)"#
    )

    static func getHidden(_ line: String) -> String {
        let fields = withoutAddressFields(withShortNumberFields(withoutOrganization(line)))

        return withoutAddresses(withShortNumbers(fields), keepingFields: true)
    }

    static func getHidden(text: String) -> String { withoutAddresses(withShortNumbers(text), keepingFields: false) }

    static func getHidden(_ value: String, of field: String) -> String {
        getHidden(text: addressFields.contains(field) ? withoutAddress(value) : value)
    }

    static func getAddresses(in line: String) -> [(address: String, end: Int)] {
        let whole = line as NSString
        let range = NSRange(location: 0, length: whole.length)
        let fields = addressField.matches(in: line, range: range).map(\.range)

        return address.matches(in: line, range: range).compactMap { match in
            guard whole.substring(with: match.range(at: 2)) == "@" else { return nil }
            let (field, name) = split(whole.substring(with: match.range(at: 1)))
            let start = match.range.location + field.utf16.count
            let isInAField = fields.first { NSLocationInRange(start, $0) }.map { $0.location == start }
            guard isInAField ?? true else { return nil }
            let bare = isInAField == nil ? String(name.drop { openingSigns.contains($0) }) : name

            return (bare + "@" + whole.substring(with: match.range(at: 3)), NSMaxRange(match.range(at: 3)))
        }
    }

    static func getShortNumber(_ number: String) -> String { String(number.prefix(8)) }

    private static func withoutOrganization(_ text: String) -> String {
        guard text.contains(" tokenOrg=") else { return text }

        return replace(organization, in: text) { _, _ in hidden }
    }

    private static func withShortNumberFields(_ line: String) -> String {
        replace(numberField, in: line) { match, whole in whole.substring(with: match.range(at: 1)) }
    }

    private static func withoutAddressFields(_ line: String) -> String {
        guard line.contains("@") else { return line }

        return replace(addressField, in: line) { match, whole in withoutAddress(whole.substring(with: match.range)) }
    }

    private static func withoutAddress(_ value: String) -> String {
        guard let at = value.lastIndex(of: "@") else { return value }
        let first = value[..<at].first { $0.isLetter || $0.isNumber }

        return (first.map(String.init) ?? "") + "…" + value[at...]
    }

    private static func withShortNumbers(_ text: String) -> String {
        replace(number, in: text) { match, whole in whole.substring(with: match.range(at: 1)) }
    }

    private static func withoutAddresses(_ text: String, keepingFields: Bool) -> String {
        guard text.contains("@") || text.contains("40") else { return text }

        return replace(address, in: text) { match, whole in
            let run = whole.substring(with: match.range(at: 1))
            let (field, name) = keepingFields ? split(run) : ("", run)

            return field + getShortName(name) + whole.substring(with: match.range(at: 2))
        }
    }

    private static func split(_ run: String) -> (field: String, name: String) {
        guard let sign = run.firstIndex(of: "=") else { return ("", run) }
        let key = String(run[..<sign])
        let name = String(run[run.index(after: sign)...])
        let isAField = addressFields.contains(key) || textFields.contains(key)
        let isHidden = !name.isEmpty && getShortName(name) == name

        return isAField || isHidden ? (key + "=", name) : ("", run)
    }

    private static func getShortName(_ name: String) -> String {
        guard !name.isEmpty else { return name }
        guard let first = name.firstIndex(where: { $0.isLetter || $0.isNumber }) else { return "…" }

        return name[...first].filter { $0 != "\"" } + "…"
    }

    private static func replace(
        _ expression: NSRegularExpression,
        in text: String,
        with getReplacement: (NSTextCheckingResult, NSString) -> String
    ) -> String {
        let whole = text as NSString
        let result = NSMutableString(string: text)
        let matches = expression.matches(in: text, range: NSRange(location: 0, length: whole.length))
        for match in matches.reversed() {
            result.replaceCharacters(in: match.range, with: getReplacement(match, whole))
        }

        return result as String
    }

    private static func createExpression(_ pattern: String) -> NSRegularExpression {
        do {
            return try NSRegularExpression(pattern: pattern, options: [.dotMatchesLineSeparators])
        } catch {
            preconditionFailure("the pattern does not compile: \(pattern)")
        }
    }
}
