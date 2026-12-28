import Foundation

extension UsagePollBatch {
    func respecting(_ memory: LoginMemory) -> UsagePollBatch {
        var batch = self
        for (id, login) in logins where !login.isWorn && !provenOwn.contains(id) {
            guard let owner = memory.getOwnerNamedByTheSwitch(for: id, holding: login),
                  troubles[id]?.isAboutAnothersLogin != true
            else { continue }
            batch.refuse(id, asTheLoginOf: owner)
        }

        return batch
    }
}

extension AutoSwitchWatch {
    static func findAnotherOwner(
        of login: SeenLogin,
        askingWith token: String?,
        for hat: (id: String, isWearing: Bool),
        in batch: inout Batch,
        world: UsageWorld
    ) -> String? {
        let memory = world.memory
        guard login.hasAToken, let account = memory.hats.first(where: { $0.id == hat.id }) else { return nil }
        let refusedOwner = hat.isWearing
            ? nil
            : memory.getOwnerNamedByTheSwitch(for: hat.id, holding: login)
        guard let ownership = Self.getOwnership(
            of: login,
            askingWith: token,
            for: account,
            in: &batch,
            world: world
        ) else { return refusedOwner }
        batch.ownerships[hat.id] = ownership
        switch ownership {
        case .anothers(let owner):
            return owner
        case .own where batch.namedInThisPoll.contains(login.fingerprint):
            batch.provenOwn.insert(hat.id)
            return nil
        case .own, .stranger, .unanswered:
            return refusedOwner
        }
    }

    private static func getOwnership(
        of login: SeenLogin,
        askingWith token: String?,
        for account: Account,
        in batch: inout Batch,
        world: UsageWorld
    ) -> LoginOwnership? {
        if batch.owners.getIdentity(of: login) == nil {
            guard let token else { return nil }
            if let reason = batch.unanswered[login.fingerprint] { return .unanswered(reason) }
            let answer = world.profile(token)
            guard let identity = answer.identity else {
                let reason = answer.trouble ?? "unreadable"
                batch.unanswered[login.fingerprint] = reason
                return .unanswered(reason)
            }
            batch.owners.note(identity, of: login)
            batch.namedInThisPoll.insert(login.fingerprint)
        }

        return batch.owners.getIdentity(of: login).map {
            LoginOwners.getOwnership(of: account, saidToBe: $0, among: world.memory.hats)
        }
    }
}
