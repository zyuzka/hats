import Foundation

struct LoginFile {
    static let name = ".credentials.json"

    let url: URL?

    init(of configuration: CLIConfiguration) {
        url = CLIState.findLoginFolder(environment: configuration.variables, home: configuration.home)?
            .appendingPathComponent(Self.name)
    }

    var holdsALogin: Bool {
        url.flatMap { try? Data(contentsOf: $0) }.map { LiveLoginState.of($0).isHolding } ?? false
    }
}

extension AccountStore {
    func requireTheLoginIsNotInAFile(_ live: Data?, in configuration: CLIConfiguration) throws {
        let file = LoginFile(of: configuration)
        guard live == nil, file.holdsALogin, let path = file.url?.path else { return }

        throw SwitchError.liveLoginIsInAFile(path)
    }
}
