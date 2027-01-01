import Foundation

extension CodexDesk {
    func findAccessToken(of hat: CodexTicket) -> String? {
        findLogin(of: hat).flatMap(CodexAuth.init(data:))?.accessToken
    }

    private func findLogin(of hat: CodexTicket) -> Data? {
        if let pending = heldFromRelogin[hat.id] ?? held[hat.id] { return pending }
        do {
            if let live = try world.home.readLive(), CodexAuth(data: live)?.owner == hat.owner { return live }
        } catch {
            return nil
        }
        guard !mustWaitForTheSlot(of: hat, since: .distantPast) else { return nil }

        return try? heldOrStored(hat)
    }
}
