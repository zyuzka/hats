import Foundation

final class QuitFlow {
    private let turns: ClaudeTurns
    private let look: (@escaping ([Session]?) -> Void) -> Void
    private let findCost: ([Session]?) -> String?
    private let confirm: (_ cost: String, _ answer: @escaping (Bool) -> Void) -> Void
    private let terminate: () -> Void
    private var isAsking = false

    init(
        turns: ClaudeTurns,
        look: @escaping (@escaping ([Session]?) -> Void) -> Void,
        findCost: @escaping ([Session]?) -> String?,
        confirm: @escaping (_ cost: String, _ answer: @escaping (Bool) -> Void) -> Void,
        terminate: @escaping () -> Void
    ) {
        self.turns = turns
        self.look = look
        self.findCost = findCost
        self.confirm = confirm
        self.terminate = terminate
    }

    func quit() {
        guard !isAsking else { return }
        isAsking = true
        turns.pause()
        look { [self] live in
            guard let cost = findCost(live) else { return terminate() }
            confirm(cost) { [self] isConfirmed in
                guard !isConfirmed else { return terminate() }
                isAsking = false
                turns.resume()
            }
        }
    }
}
