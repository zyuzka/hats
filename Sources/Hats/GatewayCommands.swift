import Foundation

final class GatewayCommands {
    typealias Look = (@escaping ([Session]?) -> Void) -> Void

    private let look: Look
    private var latest = 0

    init(look: @escaping Look) { self.look = look }

    func dropTheEarlier() { latest += 1 }

    func run(
        deciding decide: @escaping ([Session]?) -> GatewayStopDecision,
        beforeAsking settle: @escaping (_ ask: @escaping () -> Void) -> Void,
        hasConfirmed: @escaping (_ cost: String) -> Bool,
        then act: @escaping (_ isConfirmed: Bool) -> Void
    ) {
        dropTheEarlier()
        let own = latest
        look { [self] live in
            guard own == latest else { return }
            guard case .ask(let cost) = decide(live) else { return act(true) }
            settle { [self] in
                guard own == latest else { return }
                let isConfirmed = hasConfirmed(cost)
                guard own == latest else { return }
                act(isConfirmed)
            }
        }
    }
}

struct RetiredListener: Equatable {
    let port: Int?
    let change: Int
}

struct RetiredListenerRelease {
    let find: () -> RetiredListener?
    let look: GatewayCommands.Look
    let close: () -> Void

    func start() {
        guard let asked = find() else { return }
        look { live in
            let verdict = GatewayRetirement.verdict(
                hasRetired: true,
                retiredPort: asked.port,
                sessions: live
            )
            guard find() == asked, verdict == .releaseIt else { return }
            close()
        }
    }
}
