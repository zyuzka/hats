import Foundation

final class SignInInFlight {
    var run: SignInRun?
    var commandToStartAgain: SignInCommand?

    var isInFlight: Bool {
        guard let run else { return false }

        return run.isInFlight || (commandToStartAgain != nil && run.isEndedWithoutRunning)
    }
}
