import Foundation

struct AccountsFile {
    let keychain: KeychainWorld

    var location: URL?

    var url: URL { location ?? StateDirectory.url.appendingPathComponent("accounts.json") }

    struct Contents: Codable {
        var accounts: [Account]
        var activeID: String?
        var codexActiveID: String?
    }

    enum Loaded {
        case contents(Contents)
        case nothingYet
        case unusable(SwitchError)
    }

    func load() -> Loaded {
        let path = url.path
        let exists = FileManager.default.fileExists(atPath: path)
        if !exists {
            let parked: [String]
            do {
                parked = try keychain.parkedAccountIDs() + keychain.codexParkedAccountIDs()
            } catch {
                return .unusable(.keychainUnlistable(path, cause: error.localizedDescription))
            }

            return parked.isEmpty ? .nothingYet : .unusable(.indexLost(path))
        }
        guard let data = try? Data(contentsOf: url) else { return .unusable(.indexUnreadable(path)) }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard let contents = try? decoder.decode(Contents.self, from: data) else {
            return .unusable(.indexUnreadable(path))
        }

        return .contents(contents)
    }

    func getListedIDs() throws -> Set<String> {
        switch load() {
        case .contents(let contents): return Set(contents.accounts.map(\.id))
        case .nothingYet: return []
        case .unusable(let error): throw error
        }
    }

    func save(_ contents: Contents) throws {
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        try encoder.encode(contents).write(to: url, options: .atomic)
    }
}
