import Foundation

struct LoginWatchReading {
    let identity: LiveIdentity
    let slot: LiveSlotNow
    let isDone: Bool
    let signInRunning: Bool?
    let loginInFlight: Bool
}

struct LoginWatchWorld {
    var identity: (CLIConfiguration) -> LiveIdentity
    var slot: (String) -> LiveSlotNow
    var isDone: () -> Bool
    var signInRunning: () -> Bool?
    var loginInFlight: () -> Bool

    func read(using configuration: CLIConfiguration) -> LoginWatchReading {
        LoginWatchReading(
            identity: identity(configuration),
            slot: slot(configuration.credentialService),
            isDone: isDone(),
            signInRunning: signInRunning(),
            loginInFlight: loginInFlight()
        )
    }

    static func of(store: AccountStore, signIn: SignInInFlight) -> LoginWatchWorld {
        LoginWatchWorld(
            identity: { store.getLiveIdentity(using: $0) },
            slot: { store.liveSlotNow(inSlot: $0) },
            isDone: { signIn.run?.hasSignedIn ?? false },
            signInRunning: { signIn.run?.isRunning },
            loginInFlight: { signIn.isInFlight }
        )
    }
}

struct LoginWatchReader {
    let world: LoginWatchWorld
    let queue: DispatchQueue

    static func of(world: LoginWatchWorld) -> LoginWatchReader {
        LoginWatchReader(
            world: world,
            queue: DispatchQueue(label: "dev.tmk.hats.login-watch")
        )
    }

    func read(using configuration: CLIConfiguration, then apply: @escaping (LoginWatchReading) -> Void) {
        queue.async {
            let reading = world.read(using: configuration)
            DispatchQueue.main.async { apply(reading) }
        }
    }
}
