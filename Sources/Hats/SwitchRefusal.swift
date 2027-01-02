import Foundation

enum RefusalMark: Equatable {
    case notMarked
    case marked
    case markedAgain
}

struct SwitchRefusalFlow {
    let mark: (String, Error) -> RefusalMark
    let redraw: () -> Void
    let readTheNameAgain: (_ done: @escaping () -> Void) -> Void
    let poll: () -> Void

    func take(_ error: Error, of id: String) {
        let outcome = mark(id, error)
        redraw()
        readTheNameAgain { if outcome == .marked { poll() } }
    }
}

extension AppDelegate {
    func createRefusalFlow(polling source: PollSource) -> SwitchRefusalFlow {
        SwitchRefusalFlow(
            mark: { [weak self] in self?.usage.setRefusal(of: $0, after: $1) ?? .notMarked },
            redraw: { [weak self] in self?.redraw() },
            readTheNameAgain: { [weak self] in self?.shownLogin.readAgain(then: $0) },
            poll: { [weak self] in
                guard let self else { return }
                self.usage.poll(self.hatsForUsage(), from: source)
            }
        )
    }
}
