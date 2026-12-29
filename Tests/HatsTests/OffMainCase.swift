import XCTest
@testable import Hats

final class Gate: @unchecked Sendable {
    private let condition = NSCondition()
    private var isHeld = false
    private var held = 0

    var waiting: Int {
        condition.lock()
        defer { condition.unlock() }

        return held
    }

    func hold() {
        condition.lock()
        isHeld = true
        condition.unlock()
    }

    func open() {
        condition.lock()
        isHeld = false
        condition.broadcast()
        condition.unlock()
    }

    func pass() {
        condition.lock()
        held += 1
        while isHeld, condition.wait(until: Date().addingTimeInterval(20)) {}
        held -= 1
        condition.unlock()
    }
}

class OffMainCase: ShownLoginCase {
    let claude = Gate()
    let anthropic = Gate()
    let askedOnMain = Locked<[String]>([])
    let statusAsked = Locked(0)
    let profilesAsked = Locked<[String]>([])
    var c: Account!
    var redraws = 0

    var stateFile: URL { home.appendingPathComponent(".claude.json") }

    override func setUpWithError() throws {
        try super.setUpWithError()
        c = try store.add(email: "c@b.com", browser: .safari)
        store(login: "stored-c", of: c)
        try setLive(a, token: "live-a")
        desk.syncWithTheCurrentConfiguration(reportingErrors: false)
        XCTAssertEqual(desk.shown.identity, .account(a.email))
        keychain.writes = []
        statusAsked.value = 0
        desk.redraw = { [unowned self] in redraws += 1 }
    }

    override func tearDown() {
        claude.open()
        anthropic.open()
        XCTAssertEqual(askedOnMain.value, [], "a slow question was asked on the main thread")
        super.tearDown()
    }

    override func createStore() -> AccountStore {
        AccountStore(
            osAccount: "off-main-test",
            keychain: keychain.world(),
            system: system.world(),
            index: home.appendingPathComponent("accounts.json"),
            renewals: renewals,
            fetchingTokenIdentity: { [owners, anthropic, askedOnMain, profilesAsked] token in
                Self.note("profile", in: askedOnMain)
                profilesAsked.mutate { $0.append(token) }
                let answer = owners.value[token] ?? .unreachable
                anthropic.pass()

                return answer
            }
        )
    }

    override func createSystem() -> FakeSystem {
        let system = super.createSystem()
        let (table, environment, current, copy) = (
            system.table,
            system.environmentOf,
            system.currentCopy,
            system.copyForSignIn
        )
        let file = stateFile
        system.table = { [askedOnMain] in
            Self.note("processTable", in: askedOnMain)
            return table($0)
        }
        system.environmentOf = { [askedOnMain] in
            Self.note("processEnvironment", in: askedOnMain)
            return environment($0)
        }
        system.trusts = { [askedOnMain] _ in
            Self.note("isTheRealCLI", in: askedOnMain)
            return true
        }
        system.currentCopy = { [askedOnMain] in
            Self.note("currentCopy", in: askedOnMain)
            return current()
        }
        system.copyForSignIn = { [askedOnMain] in
            Self.note("copyForSignIn", in: askedOnMain)
            return try copy($0)
        }
        system.askStatusUsing = { [askedOnMain, claude, statusAsked] _ in
            Self.note("cliStatus", in: askedOnMain)
            statusAsked.mutate { $0 += 1 }
            let name = CLIState.readNames(at: file)?.first
            claude.pass()

            return name.map { loggedIn(as: $0) }
                ?? CLI.Status(loggedIn: false, email: nil, orgName: nil, subscriptionType: nil, authMethod: nil)
        }

        return system
    }

    private static func note(_ question: String, in asked: Locked<[String]>) {
        if Thread.isMainThread { asked.mutate { $0.append(question) } }
    }

    func login(_ token: String) -> Data {
        credential(
            access: token,
            expiresAt: 2_000_000_000_000,
            refresh: "r-\(token)"
        )
    }

    func store(login token: String, of hat: Account) {
        let login = login(token)
        keychain.contents[Slot.parked(hat.id)] = login
        store.noteStored(
            hat.id,
            payload: CredentialPayload(raw: login),
            identity: CLIIdentity(oauthAccount: ["emailAddress": .string(hat.email)], userID: hat.id)
        )
    }

    func setName(_ email: String) throws {
        try JSONSerialization.data(withJSONObject: ["oauthAccount": ["emailAddress": email]]).write(to: stateFile)
    }

    func setNobody() throws { try Data("{}".utf8).write(to: stateFile) }

    func setLive(_ hat: Account, token: String) throws {
        keychain.contents[own] = login(token)
        try setName(hat.email)
    }

    func token(of hat: Account) -> String? {
        keychain.contents[Slot.parked(hat.id)].flatMap { CredentialPayload(raw: $0).accessToken }
    }

    var liveToken: String? { keychain.contents[own].flatMap { CredentialPayload(raw: $0).accessToken } }

    func ticksOfTheMainThread(for seconds: TimeInterval = 0.3) -> Int {
        var ticks = 0
        let timer = Timer.scheduledTimer(withTimeInterval: 0.01, repeats: true) { _ in ticks += 1 }
        defer { timer.invalidate() }
        RunLoop.main.run(until: Date().addingTimeInterval(seconds))

        return ticks
    }

    func assertTheWindowAnswers(line: UInt = #line) {
        XCTAssertGreaterThan(ticksOfTheMainThread(), 3, "the main thread waits for the answer", line: line)
    }

    func waitForTheQuestion(_ gate: Gate, line: UInt = #line) {
        runTheMainLoop(until: { gate.waiting > 0 })
    }

    final class Putting {
        var hasStarted = false
        var settled: Result<Bool, Error>?
        var done: Result<Bool, Error>?
        var attempts = 0
    }

    func putOn(
        _ hat: Account,
        isByHand: Bool = true,
        requiring requireStillWanted: @escaping () throws -> Void = {}
    ) -> Putting {
        let putting = Putting()
        putting.hasStarted = desk.hasStartedPuttingOn(HatToPutOn(
            hat: hat.id,
            isByHand: isByHand,
            reportingErrors: false,
            requireStillWanted: requireStillWanted,
            switching: { [unowned self] configuration in
                putting.attempts += 1

                return try store.hasSwitched(
                    to: hat.id,
                    over: nil,
                    shownIn: desk.shown.configuration,
                    meters: .unavailable,
                    targetMeters: .unavailable,
                    using: configuration
                )
            },
            settling: { putting.settled = $0 },
            refusing: { _ in },
            done: { putting.done = $0 }
        ))

        return putting
    }

    func finish(_ putting: Putting) {
        claude.open()
        anthropic.open()
        runTheMainLoop(until: { putting.done != nil })
    }
}
