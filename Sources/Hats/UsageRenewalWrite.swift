import Foundation

struct RenewalWriter {
    typealias Step = AutoSwitchWatch.RenewalStep

    let sessionSlots: () -> [String]?
    let read: (String) throws -> Data?
    let write: (String, Data) throws -> Void
    let mustWait: (String) -> Bool
    let log: (String, [String: String]) -> Void

    func getStep(writing held: HeldLogin, in service: String) -> Step {
        let login = held.login
        if let refusal = findRefusal(of: held, in: service) { return refusal }
        let current: Data?
        do {
            current = try read(service)
        } catch {
            log("renew.notStored", ["reason": "the slot could not be read back", "slot": service])
            return .notStored(
                login,
                .renewalFailed("the slot could not be read back"),
                detail: error.localizedDescription
            )
        }
        guard let current, CredentialRewrite.matches(held.sentWith, in: current) else {
            log("renew.discarded", ["reason": "the slot moved while it was renewed", "slot": service])
            return .slotMoved(login, .renewalFailed("the login moved while it was being renewed"))
        }
        guard let merged = CredentialRewrite.merged(current, with: login) else {
            log("renew.notStored", ["reason": "the credential could not be rewritten", "slot": service])
            return .trouble(.renewalFailed("the credential could not be rewritten"))
        }

        return getStep(putting: merged, for: login, in: service)
    }

    func getStandingOfTheLiveSlot(_ refreshToken: String) -> AutoSwitchWatch.LiveSlotStanding {
        guard let slots = sessionSlots() else { return .sessionsUnread }
        var standings: [AutoSwitchWatch.LiveSlotStanding] = []
        for slot in slots {
            let standing = getStanding(of: refreshToken, in: slot)
            guard standing != .carriesIt else { return .carriesIt }
            standings.append(standing)
        }

        return [.cannotBeRead, .silent].first { standings.contains($0) } ?? .doesNotCarryIt
    }

    private func getStanding(of refreshToken: String, in slot: String) -> AutoSwitchWatch.LiveSlotStanding {
        let live: Data?
        do {
            guard !mustWait(slot) else { throw SlotStillWaiting() }
            live = try read(slot)
        } catch {
            return error.isASilentKeychain ? .silent : .cannotBeRead
        }
        guard let live else { return .doesNotCarryIt }

        return CredentialRewrite.matches(refreshToken, in: live) ? .carriesIt : .doesNotCarryIt
    }

    private func findRefusal(of held: HeldLogin, in service: String) -> Step? {
        switch getStandingOfTheLiveSlot(held.sentWith) {
        case .carriesIt:
            log("renew.notStored", ["reason": "the hat was worn while it was renewed", "slot": service])
            return .carriedByTheLiveSlot(
                held.login,
                .renewalFailed("the hat was worn while its login was being renewed")
            )
        case .cannotBeRead:
            log("renew.notStored", ["reason": "the worn login could not be read", "slot": service])
            return .notStored(held.login, .renewalFailed("the worn login could not be checked"), detail: nil)
        case .silent:
            log("renew.storedUnchecked", [
                "reason": "the keychain is silent about the worn login",
                "slot": service,
            ])
            return nil
        case .sessionsUnread:
            log("renew.storedUnchecked", [
                "reason": "the running sessions could not be listed",
                "slot": service,
            ])
            return nil
        case .doesNotCarryIt:
            return nil
        }
    }

    private func getStep(putting merged: Data, for login: RenewedLogin, in service: String) -> Step {
        do {
            try write(service, merged)
        } catch {
            log("renew.notStored", [
                "detail": error.localizedDescription,
                "reason": "the keychain refused the write",
                "slot": service,
            ])
            return .notStored(
                login,
                .renewalFailed("the renewed login could not be stored"),
                detail: error.localizedDescription
            )
        }
        let written: Data?
        do {
            written = try read(service)
        } catch {
            log("renew.notStored", [
                "detail": error.localizedDescription,
                "reason": "the write could not be read back",
                "slot": service,
            ])
            return .notStored(
                login,
                .renewalFailed("the renewed login could not be read back"),
                detail: error.localizedDescription
            )
        }
        guard written == merged else {
            log("renew.notStored", ["reason": "the write did not take", "slot": service])
            return .notStored(login, .renewalFailed("the renewed login did not reach the keychain"), detail: nil)
        }
        log("renew.done", [
            "account": login.account ?? "-",
            "payload": Journal.fingerprint(merged),
            "slot": service,
        ])

        return .minted(login)
    }
}
