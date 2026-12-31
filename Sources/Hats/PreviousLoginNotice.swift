import Foundation

struct PreviousLoginNotice {
    private var told = NoteOnChange()

    mutating func findUntold(_ error: Error, of outcome: AutoSwitchOutcome) -> (title: String, body: String)? {
        guard outcome.notifies, error is PreviousLoginTooLarge,
              told.shouldWrite(error.localizedDescription) else { return nil }

        return (HatsCopy.previousLoginNotPutBack, error.localizedDescription)
    }

    mutating func forget() { told.clear() }
}
