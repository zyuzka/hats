import Foundation

enum CodexWornRenewal: Equatable {
    case fresh(Data)
    case notDue(Data)
    case elsewhere
    case needsSignIn(CodexRefusedLogin)
    case failed(String)
}

enum CodexWornStep {
    case settled(CodexWornRenewal)
    case write(Data, CodexAuth)
    case refresh(String, CodexAuth, Date)
    case refusedJustNow(CodexAuth, CodexRefusedLogin)
    case afterTheSignInAgain
}
