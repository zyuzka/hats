import Foundation

final class CodexGatewayDesk: CodexGatewayBroker {
    let desk: CodexDesk
    let state: CodexGatewayState
    var onWorn: ((String, CodexWorn, [CodexRenewed]) -> Void)?
    var onLogin: ((String, Data) -> Void)?
    var onNeedsSignIn: ((String, CodexRefusedLogin) -> Void)?
    var onAllAtLimit: ((CodexLimitReached) -> Void)?

    static let allAtLimitQuiet: TimeInterval = 600

    private var lastToldAllAtLimit: Date?
    private let hatsLock = NSLock()
    private var storedHats = CodexGatewayHats(allowed: CodexAllowedPairs(), forThePoll: .inside(CodexAllowedPairs()))

    init(desk: CodexDesk, state: CodexGatewayState) {
        self.desk = desk
        self.state = state
        desk.rereadTheGatewayLogin = { [weak self] in self?.readTheLiveFile() }
    }

    var hats: CodexGatewayHats {
        get {
            hatsLock.lock()
            defer { hatsLock.unlock() }
            return storedHats
        }
        set {
            hatsLock.lock()
            defer { hatsLock.unlock() }
            storedHats = newValue
        }
    }

    var world: CodexWorld { desk.world }

    func unauthorized(_ refused: CodexGatewayLogin, then: @escaping (CodexGatewayRecovery) -> Void) {
        world.run { [self] in
            if let current = state.login, current.hatID != refused.hatID { return then(.retry(current)) }
            guard let hat = hats.all.first(where: { $0.id == refused.hatID }) else { return then(.needsSignIn) }
            desk.renewWorn(hat, refused: refused.accessToken) { [self] renewal in
                switch renewal {
                case .fresh(let data), .notDue(let data):
                    world.onMain { self.onLogin?(hat.id, data) }
                    then(state.login.map(CodexGatewayRecovery.retry) ?? .unreachable)
                case .needsSignIn(let login):
                    markTheHat(of: refused, login)
                    then(.needsSignIn)
                case .elsewhere:
                    guard let current = state.login, current.hatID != refused.hatID else { return then(.unreachable) }
                    then(.retry(current))
                case .failed:
                    then(.unreachable)
                }
            }
        }
    }

    func tellAllAtLimit(
        _ hats: CodexGatewayHats,
        tried earlier: Set<String>,
        refusedBy refused: String,
        wearing: String
    ) {
        let tried = earlier.union([refused])
        guard hats.hasEveryoneRefused(tried, wearing: wearing) else { return }
        let now = world.now()
        let getTitle = { id in hats.all.first { $0.id == id }?.title ?? "a hat that is gone" }
        let limit = CodexLimitReached(
            refusedBy: getTitle(refused),
            worn: getTitle(wearing),
            hasMoved: tried.count > 1,
            passedOver: hats.findPassedOver(tried),
            notAllowed: hats.findNotAllowed(tried, wearing: wearing)
        )
        Journal.log("codexGateway.allAtLimit", [
            "notAllowed": String(limit.notAllowed.count),
            "tried": String(tried.count),
        ])
        if let told = lastToldAllAtLimit, now.timeIntervalSince(told) < Self.allAtLimitQuiet { return }
        lastToldAllAtLimit = now
        world.onMain { self.onAllAtLimit?(limit) }
    }

    func refusedAgain(_ login: CodexGatewayLogin, then: @escaping (CodexGatewayRecovery) -> Void) {
        world.run { [self] in
            guard let hat = hats.all.first(where: { $0.id == login.hatID }),
                  let token = desk.findAccessToken(of: hat) else { return then(.needsSignIn) }
            guard token != login.accessToken else {
                markTheHat(of: login, CodexRefusedLogin(why: "the upstream refused the renewed login", mark: nil))
                return then(.needsSignIn)
            }
            noteARefusalOfAnEarlierLogin(login)
            readTheLiveFile()
            guard let current = state.login, current.accessToken != login.accessToken else { return then(.unreachable) }
            then(.retry(current))
        }
    }

    private func markTheHat(of refused: CodexGatewayLogin, _ login: CodexRefusedLogin) {
        world.onMain { [self] in
            if let current = state.login, current.hatID == refused.hatID, current.accessToken != refused.accessToken {
                return noteARefusalOfAnEarlierLogin(refused)
            }
            onNeedsSignIn?(refused.hatID, login)
        }
    }

    private func noteARefusalOfAnEarlierLogin(_ login: CodexGatewayLogin) {
        Journal.log("codexGateway.refusalOfAnEarlierLogin", ["hat": String(login.hatID.prefix(8))])
    }

    func renewTheWorn(_ hat: CodexTicket) {
        world.run { [self] in
            desk.renewWorn(hat, refused: nil) { [self] renewal in
                switch renewal {
                case .fresh(let data):
                    world.onMain { self.onLogin?(hat.id, data) }
                case .needsSignIn(let refused):
                    world.onMain { self.onNeedsSignIn?(hat.id, refused) }
                case .notDue, .elsewhere, .failed:
                    break
                }
            }
        }
    }

    func noticeTheLiveFile() {
        world.run { [self] in readTheLiveFile() }
    }

    func readTheLiveFile() {
        guard let live = try? world.home.readLiveChecked(), let owner = CodexAuth(data: live)?.owner,
              let hat = hats.all.first(where: { $0.owner == owner }) else {
            if state.login != nil { Journal.log("codexGateway.nothingWorn") }
            state.takeOff()
            return
        }
        let before = state.login
        guard let login = state.wear(hatID: hat.id, auth: live) else {
            Journal.log("codexGateway.loginUnusable", ["hat": String(hat.id.prefix(8))])
            state.takeOff()
            return
        }
        guard login != before else { return }
        Journal.log("codexGateway.loginRead", ["hat": String(hat.id.prefix(8)), "shift": String(login.shift)])
    }
}
