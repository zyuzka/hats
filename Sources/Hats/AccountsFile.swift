import Foundation

struct AccountsFile {
    let keychain: KeychainWorld

    var location: URL?

    static var usual: URL { StateDirectory.url.appendingPathComponent("accounts.json") }

    var url: URL { location ?? Self.usual }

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
        guard let contents = try? Self.getContents(of: data) else { return .unusable(.indexUnreadable(path)) }

        return .contents(contents)
    }

    static func getContents(of data: Data) throws -> Contents {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601

        return try decoder.decode(Contents.self, from: data)
    }

    static func closeToOthers(at url: URL = usual) {
        do {
            try PrivateFile(url: url).closeToOthers()
        } catch {
            Journal.log("accounts.notClosedToOthers", ["reason": error.localizedDescription])
        }
    }

    func getListedIDs() throws -> Set<String> {
        switch load() {
        case .contents(let contents): return Set(contents.accounts.map(\.id))
        case .nothingYet: return []
        case .unusable(let error): throw error
        }
    }

    func save(_ contents: Contents) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        try PrivateFile(url: url).replace(with: encoder.encode(contents), onlyOver: nil)
    }
}
