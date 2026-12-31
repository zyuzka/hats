import Foundation

struct LoginFile {
    static let name = ".credentials.json"

    let url: URL?

    init(of configuration: CLIConfiguration) {
        url = CLIState.findLoginFolder(environment: configuration.variables, home: configuration.home)?
            .appendingPathComponent(Self.name)
    }

    func holdsALogin(at now: Date = Date()) -> Bool {
        guard let url, let data = try? PrivateFile(url: url).read(),
              case .holding(let endsAt) = LiveLoginState.of(data) else { return false }

        return endsAt.map { $0 > now } ?? true
    }
}

extension AccountStore {
    func requireTheLoginIsNotInAFile(_ live: Data?, in configuration: CLIConfiguration) throws {
        let file = LoginFile(of: configuration)
        guard live == nil, file.holdsALogin(), let path = file.url?.path else { return }

        throw SwitchError.liveLoginIsInAFile(path)
    }
}
