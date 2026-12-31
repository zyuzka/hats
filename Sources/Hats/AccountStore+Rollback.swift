import Foundation

extension AccountStore {
    func restoreLiveSlot(
        _ liveBefore: Data?,
        attempted: Data,
        target: Account,
        inSlot liveSlot: String,
        after cause: Error
    ) throws {
        let now = liveSlotNow(inSlot: liveSlot)
        let decision = RollbackDecision.decide(
            now: now,
            attempted: attempted,
            liveBefore: liveBefore
        )
        if decision != .restore {
            Journal.log("activate.rollback", [
                "target": target.email,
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
            if let liveBefore {
                _ = try writeVerified(
                    liveBefore,
                    to: liveSlot,
                    label: "the previous login"
                )
            } else {
                try deleteVerified(liveSlot, label: "the credential this switch wrote")
            }
        } catch is LiveLoginTooLarge where now == liveBefore.map(LiveSlotNow.holding) {
            rollbackError = nil
        } catch {
            rollbackError = error
        }
        Journal.log("activate.rollback", [
            "target": target.email,
            "restored": rollbackError == nil
                ? Journal.fingerprint(liveBefore) : "failed",
            "reason": cause.localizedDescription,
            "rollbackFailure": rollbackError?.localizedDescription ?? "none",
        ])
        guard let rollbackError else { return }

        throw createRollbackError(
            rollbackError,
            liveBefore: liveBefore,
            isHatLive: now == .holding(attempted),
            target: target,
            after: cause
        )
    }

    private func createRollbackError(
        _ error: Error,
        liveBefore: Data?,
        isHatLive: Bool,
        target: Account,
        after cause: Error
    ) -> Error {
        guard let size = error as? LiveLoginTooLarge else {
            return SwitchError.rollbackFailed(
                target.display,
                cause: cause.localizedDescription,
                rollback: error.localizedDescription
            )
        }

        return PreviousLoginTooLarge(
            hat: target.display,
            isHatLive: isHatLive,
            owner: findHat(storing: liveBefore)?.display,
            cause: cause.localizedDescription,
            size: size
        )
    }

    private func findHat(storing login: Data?) -> Account? {
        guard let login else { return nil }

        return claudeHats.first { operation?.findStored(in: Slot.parked($0.id)) == .some(.some(login)) }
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
        liveBefore: Data?,
        target: Account,
        inSlot liveSlot: String,
        _ step: () throws -> Result
    ) throws -> Result {
        do {
            return try step()
        } catch let size as LiveLoginTooLarge {
            Journal.log("activate.tooLarge", [
                "target": target.email,
                "bytes": String(size.loginBytes),
                "commandBytes": String(size.commandBytes),
            ])
            throw HatLoginTooLarge(hat: target.display, size: size)
        } catch {
            try restoreLiveSlot(
                liveBefore,
                attempted: incoming,
                target: target,
                inSlot: liveSlot,
                after: error
            )
            throw error
        }
    }
}
