import Foundation

extension HatsCopy {
    static let signInInFlight =
        "Hats runs one sign-in at a time. Its window may be behind other windows, or on "
            + "another desktop."

    static let signInOfAnEarlierLaunch =
        "Its window closed with Hats. Finish it in the browser, or cancel it here and sign in again. Only one "
            + "sign-in can go on at a time."

    static func earlierSignInStillRunning(_ pid: Int32) -> String {
        "The sign-in from before the restart of Hats did not stop when Hats asked it to. Nothing was changed. "
            + "Quit process \(pid) in Activity Monitor, then try again."
    }

    static let signInBeingPrepared =
        "Hats asks Claude Code who is logged in before it opens the sign-in, so there is no window to show "
            + "yet. Only one sign-in can go on at a time."

    static let signInCodeNotTaken =
        "Claude Code did not take the code. If the browser says you are signed in, wait a moment; "
            + "otherwise press Cancel and sign in again."

    static func signingInAs(_ email: String?) -> String {
        guard let email, !email.isEmpty else { return "Signing in" }
        return "Signing in as \(email)"
    }

    static func signInStage(_ stage: SignInStage) -> String {
        switch stage {
        case .starting:
            return "Starting the sign-in\u{2026}"
        case .waitingForTheCode:
            return "Finish the sign-in in the browser. If the page shows a code, paste it here."
        case .working:
            return "Working\u{2026}"
        }
    }

    static func signInFailed(_ status: Int32) -> String {
        "The sign-in command stopped with status \(status). Nothing was stored. The full output is "
            + "in last-sign-in.log."
    }
}
