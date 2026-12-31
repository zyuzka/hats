import Foundation

enum JournalPrivacy {
    static let hidden = "hidden"

    private static let at = #"(?:@|%(?:25)*40)"#
    private static let inAName = #"[^\s"<>()\[\]{},;:=/\\|&?@]"#
    private static let picture = #"[1-9]x\.(?:png|jpe?g|gif|heic|tiff?|pdf|svg|webp|icns)(?![\p{L}\p{N}.-])"#
    private static let domain = #"[\p{L}\p{N}\p{M}-]+(?:\.[\p{L}\p{N}\p{M}-]+)*\.\p{L}[\p{L}\p{N}\p{M}-]*"#

    private static let name = #"(?:"([^"\r\n]+)"|(?<!"# + inAName + #")("# + inAName + #"+))"#
    private static let address = createExpression(
        name + "(" + at + ")(?!" + picture + ")(?=" + domain + ")"
    )
    private static let number = createExpression(
        #"(?<![0-9A-Fa-f])([0-9A-Fa-f]{8})-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{12}(?![0-9A-Fa-f])"#
    )
    private static let organization = createExpression(#"(?<= tokenOrg=)(?!- tokenSays=).*(?= tokenSays=)"#)

    static func getHidden(_ text: String) -> String {
        withoutAddresses(withShortNumbers(withoutOrganization(text)))
    }

    static func getShortNumber(_ number: String) -> String { String(number.prefix(8)) }

    private static func withoutOrganization(_ text: String) -> String {
        guard text.contains(" tokenOrg=") else { return text }

        return replace(organization, in: text) { _, _ in hidden }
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
