import Foundation

struct JournalHats {
    private let hats: [(address: NSRegularExpression, number: String)]

    init(_ accounts: [Account]) {
        hats = Dictionary(grouping: accounts) { Account.normalizedAddress($0.email) }.compactMap { address, holders in
            guard address.contains("@"), holders.count == 1, let hat = holders.first else { return nil }

            return Self.createExpression(for: address).map { ($0, hat.shortNumber) }
        }
    }

    static func load() -> JournalHats { load(from: AccountsFile.usual) }

    static func load(from url: URL) -> JournalHats {
        guard let data = try? PrivateFile(url: url).read(),
              let contents = try? AccountsFile.getContents(of: data)
        else { return JournalHats([]) }

        return JournalHats(contents.accounts)
    }

    func getNumbered(_ line: String) -> String {
        guard line.contains("@") else { return line }

        return hats.reduce(line) { text, hat in
            hat.address.stringByReplacingMatches(
                in: text,
                range: NSRange(text.startIndex..., in: text),
                withTemplate: "$0 (hat \(hat.number))"
            )
        }
    }

    private static func createExpression(for address: String) -> NSRegularExpression? {
        try? NSRegularExpression(
            pattern: #"(?<![^\s"'<(\[,;:=])"#
                + NSRegularExpression.escapedPattern(for: address)
                + #"(?![\p{L}\p{N}-]|\.[\p{L}\p{N}])"#,
            options: [.caseInsensitive]
        )
    }
}
