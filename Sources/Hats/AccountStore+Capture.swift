import Foundation

extension AccountStore {
    func capture(into id: String, using configuration: CLIConfiguration) throws {
        try requireReadableIndex()
        guard claudeHats.contains(where: { $0.id == id }) else {
            throw SwitchError.unknownAccount(id)
        }
        guard let live = try keychain.read(configuration.credentialService) else {
            throw SwitchError.nothingToCapture
        }
        guard let liveEmail = getLiveIdentity(using: configuration).email else {
            throw SwitchError.identityUnknown
        }
        try capture(
            into: id,
            observing: liveEmail,
            credential: live,
            using: configuration,
            activating: true
        )
    }
}
