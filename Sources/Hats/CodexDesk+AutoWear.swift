import Foundation

struct CodexAutoPick {
    let target: CodexTicket
    let insteadOf: String
    let among: [CodexTicket]
}

enum CodexPickedWear {
    case worn(CodexWorn, among: [CodexTicket])
    case moved
    case notWanted
    case failed(String)
}

extension CodexDesk {
    func wear(
        _ target: CodexTicket,
        insteadOf expected: String,
        among hats: [CodexTicket],
        isStillWanted: @escaping CodexWantedCheck,
        then: @escaping (CodexAutoWear) -> Void
    ) {
        let pick = CodexAutoPick(target: target, insteadOf: expected, among: hats)
        wear(deciding: { isStillWanted() ? pick : nil }, then: then)
    }

    func wear(deciding decide: @escaping () -> CodexAutoPick?, then: @escaping (CodexAutoWear) -> Void) {
        inLine(.wear, isOnTheQueue: false) { [self] job in
            let picked = wearByDecision(decide, hush: job)
            return { [self] in
                let wear: CodexAutoWear
                switch picked {
                case .worn(let worn, let hats): wear = .worn(worn, renewTheParked(after: worn, among: hats))
                case .moved: wear = .moved
                case .notWanted: wear = .notWanted
                case .failed(let reason): wear = .failed(reason)
                }
                world.onMain { then(wear) }
            }
        }
    }

    private func wearByDecision(
        _ decide: @escaping () -> CodexAutoPick?,
        hush job: CodexWriteJob?
    ) -> CodexPickedWear {
        var decided: CodexAutoPick?
        _ = world.askOnMain {
            decided = decide()
            return decided != nil
        }
        guard let pick = decided else { return .notWanted }
        guard isStillWorn(pick.insteadOf, among: pick.among) else { return .moved }
        let owner = pick.among.first { $0.id == pick.insteadOf }?.owner
        switch wearOrRefuse(pick.target, among: pick.among, over: owner, hush: job) {
        case .success(let worn): return .worn(worn, among: pick.among)
        case .failure(CodexError.liveMoved): return .moved
        case .failure(let error): return .failed(error.localizedDescription)
        }
    }
}
