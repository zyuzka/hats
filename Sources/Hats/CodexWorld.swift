import Foundation

struct CodexTicket: Equatable {
    let id: String
    let owner: CodexOwner
    let title: String
    let needsSignIn: Bool
    let refusedRenewal: String?
    var refusedAt: Date?

    func isFreedFromTheRefusal(by auth: CodexAuth) -> Bool {
        guard let refusedAt, auth.owner == owner, auth.problem == nil else { return false }
        if let refusedRenewal { return auth.renewalMark != refusedRenewal }
        guard let issuedAt = auth.lastRefresh else { return false }

        return issuedAt.timeIntervalSince1970.rounded(.down) > refusedAt.timeIntervalSince1970.rounded(.down)
    }
}

struct CodexWorld {
    var home: CodexHome
    var keychain: KeychainWorld
    var send: (URLRequest) -> (status: Int, body: Data?)
    var now: () -> Date
    var run: (@escaping () -> Void) -> Void
    var onMain: (@escaping () -> Void) -> Void
    var askOnMain: (() -> Bool) -> Bool = { Thread.isMainThread ? $0() : DispatchQueue.main.sync(execute: $0) }
    var pause: (TimeInterval, @escaping () -> Void) -> Void = { seconds, next in
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + seconds, execute: next)
    }
    var waitForCodex: TimeInterval = 30
    var sendUsage: ((URLRequest) -> (status: Int, body: Data?))?
    var runUsage: ((@escaping () -> Void) -> Void)?
    var rereadServiceLogin: ((String, Data) -> Void)?
    var quietDoor: CodexQuietDoor?

    static func oneShot(within budget: TimeInterval) -> (URLRequest) -> (status: Int, body: Data?) {
        { request in OneShotRequest.answer(to: request, within: budget, unreachable: (0, nil)) { ($0, $1) } }
    }

    static func real(keychain: KeychainWorld) -> CodexWorld {
        let queue = DispatchQueue(label: "hats.codex", qos: .utility)
        let usageQueue = DispatchQueue(label: "hats.codex-usage", qos: .utility)
        var world = CodexWorld(
            home: .real,
            keychain: keychain,
            send: { request in
                OneShotRequest.answer(to: request, within: CodexOAuth.budget, unreachable: (0, nil)) { ($0, $1) }
            },
            now: Date.init,
            run: { queue.async(execute: $0) },
            onMain: { DispatchQueue.main.async(execute: $0) }
        )
        world.sendUsage = oneShot(within: CodexUsageFetch.budget)
        world.runUsage = { usageQueue.async(execute: $0) }
        let reread = CodexServiceLoginReread()
        world.rereadServiceLogin = { reread.reread(for: $0, login: $1) }
        CodexServiceStaleLogin.shared.recheck = { reread.recheck() }
        world.quietDoor = CodexQuietDoor()
        return world
    }
}

enum CodexRenewed: Equatable {
    case renewed(String, Data)
    case needsSignIn(String, CodexRefusedLogin)
    case failed(String, String)
    case notSaved(String)
}

enum CodexWorn: Equatable {
    case worn(target: String, outgoing: String?, parked: Data?)
    case alreadyWorn(String)
}
