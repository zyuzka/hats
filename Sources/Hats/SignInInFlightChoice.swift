import Foundation

enum SignInInFlightChoice: Equatable {
    case showTheWindow
    case abandonIt
    case leaveItAlone
}

struct SignInInFlightQuestion {
    let title: String
    let text: String
    let buttons: [String]
    private let choices: [SignInInFlightChoice]

    static let ofAnEarlierLaunch = SignInInFlightQuestion(
        title: "A sign-in from before the restart of Hats is still running",
        text: HatsCopy.signInOfAnEarlierLaunch,
        buttons: ["Cancel that sign-in", "Cancel"],
        choices: [.abandonIt, .leaveItAlone]
    )

    static func of(isPreparing: Bool) -> SignInInFlightQuestion {
        guard isPreparing else {
            return SignInInFlightQuestion(
                title: "A sign-in is already running",
                text: HatsCopy.signInInFlight,
                buttons: ["Show it", "Cancel that sign-in", "Cancel"],
                choices: [.showTheWindow, .abandonIt, .leaveItAlone]
            )
        }

        return SignInInFlightQuestion(
            title: "Hats is still getting a sign-in ready",
            text: HatsCopy.signInBeingPrepared,
            buttons: ["Cancel that sign-in", "Cancel"],
            choices: [.abandonIt, .leaveItAlone]
        )
    }

    func getChoice(_ chosen: Int) -> SignInInFlightChoice {
        choices.indices.contains(chosen) ? choices[chosen] : .leaveItAlone
    }
}
