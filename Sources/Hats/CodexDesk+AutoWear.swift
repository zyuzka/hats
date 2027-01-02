import Foundation

enum CodexAutoWear: Equatable {
    case worn(CodexWorn, [CodexRenewed])
    case moved
    case notWanted
    case failed(String)
}

struct CodexAutoPick {
    let target: CodexTicket
    let insteadOf: String
    let among: [CodexTicket]
    let mayLeave: CodexLeaveCheck
}

enum CodexPickedWear {
    case worn(CodexWorn, among: [CodexTicket])
    case moved
    case notWanted
    case failed(String)
}

extension CodexDesk {
    func wear(deciding decide: @escaping () -> CodexAutoPick?, then: @escaping (CodexAutoWear) -> Void) {
        inLine(.wear, isOnTheQueue: false, skipping: nil) { [self] job in
            let picked = getDecidedWear(decide, hush: job)
            return { [self] in
                let wear: CodexAutoWear
                switch picked {
                case .worn(let worn, let hats): wear = .worn(worn, getRenewalsOfTheParked(after: worn, among: hats))
                case .moved: wear = .moved
                case .notWanted: wear = .notWanted
                case .failed(let reason): wear = .failed(reason)
                }
                world.onMain { then(wear) }
            }
        }
    }

    private func getDecidedWear(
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
        let result = getWearResult(
            pick.target,
            among: pick.among,
            over: owner,
            mayLeave: pick.mayLeave,
            needsALiveLogin: true,
            hush: job
        )
        switch result {
        case .success(let worn): return .worn(worn, among: pick.among)
        case .failure(CodexError.liveMoved): return .moved
        case .failure(CodexError.changedMeanwhile): return .notWanted
        case .failure(let error): return .failed(error.localizedDescription)
        }
    }
}
