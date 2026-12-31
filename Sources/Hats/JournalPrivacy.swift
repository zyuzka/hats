import Foundation

enum JournalPrivacy {
    static let hidden = "hidden"

    static let addressFields: Set<String> = [
        "account",
        "expected",
        "expecting",
        "from",
        "heldBy",
        "identity",
        "owner",
        "said",
        "stampSays",
        "stated",
        "target",
        "to",
        "tokenSays",
        "wearing",
    ]

    private static let at = #"(?:@|%(?:25)*40)"#
    private static let inAName = #"[^\s"<>()\[\]{},;:=/\\|&?@]"#
    private static let endOfAName = #"[=|&?{}]*"#
    private static let picture = #"[1-9]x\.(?:png|jpe?g|gif|heic|tiff?|pdf|svg|webp|icns)(?![\p{L}\p{N}.-])"#
    private static let domain = #"[\p{L}\p{N}\p{M}-]+(?:\.[\p{L}\p{N}\p{M}-]+)*\.\p{L}[\p{L}\p{N}\p{M}-]*"#

    private static let name = #"(?:"([^"\r\n]+)"|(?<!"# + inAName + #")("# + inAName + "+" + endOfAName + "))"
    private static let address = createExpression(
        name + "(" + at + ")(?!" + picture + ")(?=" + domain + ")"
    )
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
        getHidden(text: withoutAddressFields(withShortNumberFields(withoutOrganization(line))))
    }

    static func getHidden(text: String) -> String { withoutAddresses(withShortNumbers(text)) }

    static func getHidden(_ value: String, of field: String) -> String {
        addressFields.contains(field) ? withoutAddress(value) : value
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

    private static func withoutAddresses(_ text: String) -> String {
        guard text.contains("@") || text.contains("40") else { return text }

        return replace(address, in: text) { match, whole in
            let isQuoted = match.range(at: 1).location != NSNotFound
            let name = whole.substring(with: match.range(at: isQuoted ? 1 : 2))
            let separator = whole.substring(with: match.range(at: 3))

            return getShortName(name) + separator
        }
    }

    private static func getShortName(_ name: String) -> String {
        guard let first = name.firstIndex(where: { $0.isLetter || $0.isNumber }) else { return "…" }

        return name[...first] + "…"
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
