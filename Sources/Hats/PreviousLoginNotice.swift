import Foundation

struct PreviousLoginNotice {
    private var told = NoteOnChange()
    private var toldAt: Date?

    mutating func findUntold(
        _ error: Error,
        of outcome: AutoSwitchOutcome,
        at now: Date = Date()
    ) -> (title: String, body: String)? {
        guard outcome.notifies, error is PreviousLoginTooLarge,
              told.shouldWrite(error.localizedDescription) else { return nil }
        toldAt = now

        return (HatsCopy.previousLoginNotPutBack, error.localizedDescription)
    }

    mutating func forget() { told.clear() }

    mutating func forget(whenProvenAt provenAt: Date?) {
        guard let provenAt, let toldAt, provenAt > toldAt else { return }
        forget()
    }
}
