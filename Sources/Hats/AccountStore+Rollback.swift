import Foundation

extension AccountStore {
    func restoreLiveSlot(
        _ previous: PreviousLogin,
        attempted: Data,
        target: Account,
        inSlot liveSlot: String,
        after cause: Error
    ) throws {
        let now = liveSlotNow(inSlot: liveSlot)
        let decision = RollbackDecision.decide(
            now: now,
            attempted: attempted,
            liveBefore: previous.login
        )
        if decision != .restore {
            Journal.log("activate.rollback", [
                "target": target.email,
                "hat": target.shortNumber,
                "restored": "left alone",
                "slot": decision == .leaveUnreadableSlotAlone ? "unreadable" : "another login",
                "reason": cause.localizedDescription,
                "rollbackFailure": "none",
            ])
            let why = cause.localizedDescription
            throw decision == .leaveUnreadableSlotAlone
                ? SwitchError.liveSlotUnreadableDuringRollback(target.display, cause: why)
                : SwitchError.liveSlotMovedDuringRollback(target.display, cause: why)
        }
        var rollbackError: Error?
        do {
            if let liveBefore = previous.login {
                _ = try writeVerified(
                    liveBefore,
                    to: liveSlot,
                    label: "the previous login"
                )
            } else {
                try deleteVerified(liveSlot, label: "the credential this switch wrote")
            }
        } catch is LiveLoginTooLarge where now == previous.login.map(LiveSlotNow.holding) {
            rollbackError = nil
        } catch {
            rollbackError = error
        }
        Journal.log("activate.rollback", [
            "target": target.email,
            "hat": target.shortNumber,
            "restored": rollbackError == nil
                ? Journal.fingerprint(previous.login) : "failed",
            "reason": cause.localizedDescription,
            "rollbackFailure": rollbackError?.localizedDescription ?? "none",
        ])
        guard let rollbackError else { return }

        throw createRollbackError(
            rollbackError,
            of: previous,
            isHatLive: now == .holding(attempted),
            target: target,
            after: cause
        )
    }

    func liveSlotNow(inSlot liveSlot: String) -> LiveSlotNow {
        do {
            guard let data = try keychain.read(liveSlot) else {
                return .empty
            }
            return .holding(data)
        } catch {
            return .unreadable
        }
    }

    func writeVerified(
        _ data: Data,
        to service: String,
        label: String
    ) throws -> Data {
        try keychain.write(service, data)
        guard let written = try keychain.read(service),
              written == data else {
            throw SwitchError.writeDidNotTake(label)
        }
        return written
    }

    func deleteVerified(_ service: String, label: String) throws {
        try keychain.delete(service)
        guard try keychain.read(service) == nil else {
            throw SwitchError.deletionDidNotTake(label)
        }
    }

    @discardableResult
    func rollingBackOnFailure<Result>(
        incoming: Data,
        previous: PreviousLogin,
        target: Account,
        inSlot liveSlot: String,
        _ step: () throws -> Result
    ) throws -> Result {
        do {
            return try step()
        } catch let size as LiveLoginTooLarge {
            throw createRefusal(of: target, for: size)
        } catch {
            try restoreLiveSlot(
                previous,
                attempted: incoming,
                target: target,
                inSlot: liveSlot,
                after: error
            )
            throw error
        }
    }
}
