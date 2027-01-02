import Foundation

extension LoginWatchRun {
    var expectedLogin: [String: String] {
        ["expecting": expecting ?? "-", "hat": JournalPrivacy.getShortNumber(hat)]
    }

    func finish() {
        guard windowClosedAt == nil else {
            duty.standDown(generation)
            releaseThePoll()
            return
        }
        releaseThePoll()
        duty.standDown(generation)
        closeTheLoginWindow()
        journaling("login.timedOut", expectedLogin)
    }

    private func releaseThePoll() {
        duty.stopPolling(generation)
        guard !observedTheLogin else { return }
        journaling("login.notObserved", expectedLogin.merging([
            "reason": windowClosedAt != nil
                ? "the login window closed and nothing arrived"
                : "the watch ran out of time",
            "lastTrouble": lastTrouble() ?? "none",
        ]) { $1 })
        syncWithWorld(
            false,
            { nil },
            configuration
        ) { [self] _ in
            configurationLeft(configuration) { return }
        }
    }
}
