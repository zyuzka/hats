import Foundation

struct PreviousLogin {
    let login: Data?
    let keptWith: Account?
    let stateFile: URL
}

extension AccountStore {
    func requireRoom(for login: Data, of target: Account, in liveSlot: String) throws {
        guard case .tooLarge(let size) = keychain.measure(liveSlot, login) else { return }

        throw createRefusal(of: target, for: size)
    }

    func createRefusal(of target: Account, for size: LiveLoginTooLarge) -> HatLoginTooLarge {
        journaling("activate.tooLarge", [
            "target": target.email,
            "bytes": String(size.loginBytes),
            "commandBytes": String(size.commandBytes),
        ])

        return HatLoginTooLarge(hat: target.display, size: size)
    }

    func createRollbackError(
        _ error: Error,
        of previous: PreviousLogin,
        isHatLive: Bool,
        target: Account,
        after cause: Error
    ) -> Error {
        guard let size = error as? LiveLoginTooLarge else {
            return SwitchError.rollbackFailed(
                target.display,
                cause: cause.localizedDescription,
                rollback: error.localizedDescription
            )
        }

        return PreviousLoginTooLarge(
            hat: target.display,
            isHatLive: isHatLive,
            owner: previous.keptWith?.display,
            stateFile: previous.stateFile.lastPathComponent,
            cause: cause.localizedDescription,
            size: size
        )
    }
}
