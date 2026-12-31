import Foundation

struct JournalHats {
    private let numbers: [String: String]

    init(_ accounts: [Account]) {
        numbers = Dictionary(grouping: accounts) { Account.normalizedAddress($0.email) }
            .compactMapValues { $0.count == 1 ? $0.first?.shortNumber : nil }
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

        let result = NSMutableString(string: line)
        for (address, end) in JournalPrivacy.getAddresses(in: line).reversed() {
            guard let number = numbers[Account.normalizedAddress(address)] else { continue }
            result.insert(" (hat \(number))", at: end)
        }

        return result as String
    }
}
