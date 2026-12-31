import XCTest
@testable import Hats

class ShownLoginCase: XCTestCase {
    let alt = ["CLAUDE_CONFIG_DIR": "/tmp/alt"]
    let window = FakeSignInWindow()
    let keychain = FakeKeychain()
    let renewals = HeldRenewals()
    let running = Locked<[[String: String]]?>([])
    let names = Locked<[String: String]>([:])
    let asked = Locked<[String]>([])
    let tokens = Locked<[String]>([])
    let owners = Locked<[String: ProfileFetch]>([:])
    var files: ClaudeCopyFiles!
    var home = URL(fileURLWithPath: "/")
    var system: FakeSystem!
    var store: AccountStore!
    var desk: ShownLoginDesk!
    var a: Account!
    var b: Account!

    var own: String { CLIState.credentialService(environment: [:]) }
    var other: String { CLIState.credentialService(environment: alt) }

    override func setUpWithError() throws {
        let override = ProcessInfo.processInfo.environment[StateDirectory.overrideName] ?? ""
        try XCTSkipIf(override.isEmpty, "a sign-in writes its log through StateDirectory")
        forgetTheSessions()
        files = try ClaudeCopyFiles()
        home = files.folder.appendingPathComponent("home")
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        try Data("{}".utf8).write(to: home.appendingPathComponent(".claude.json"))
        system = createSystem()
        store = createStore()
        a = try store.add(email: "a@b.com", browser: .safari)
        b = try store.add(email: "b@b.com", browser: .safari)
        for hat in [a, b].compactMap({ $0 }) {
            let login = credential(
                access: "stored-\(hat.email)",
                expiresAt: 2_000_000_000_000,
                refresh: "r-\(hat.email)"
            )
            keychain.contents[Slot.parked(hat.id)] = login
            store.noteStored(
                hat.id,
                payload: CredentialPayload(raw: login),
                identity: CLIIdentity(
                    oauthAccount: [
                        "accountUuid": .string("number-\(hat.email)"),
                        "emailAddress": .string(hat.email),
                    ],
                    userID: hat.id
                )
            )
        }
        try store.recordCompletedChange("the hats of the test")
        desk = createDesk()
    }

    func createStore() -> AccountStore {
        AccountStore(
            osAccount: "shown-login-test",
            keychain: keychain.world(),
            system: system.world(),
            index: home.appendingPathComponent("accounts.json"),
            renewals: renewals,
            fetchingTokenIdentity: OfflineProfile.fetch
        )
    }

    override func tearDown() {
        forgetTheSessions()
        files?.removeAll()
    }

    func forgetTheSessions() {
        CLIState.forgetTheCLIConfiguration()
        RecentSessions.shared.forget()
    }

    func createDesk() -> ShownLoginDesk {
        let desk = ShownLoginDesk(store: store)
        desk.redraw = {}
        desk.present = { XCTFail("presented without need: \($0)") }

        return desk
    }

    func createSystem() -> FakeSystem {
        let system = FakeSystem(home: home.path)
        system.variables = ["PATH": "/usr/bin:/bin"]
        system.trusts = { _ in true }
        system.table = { [running] arguments in
            running.value.map { sessions in
                sessions.indices.map { index in
                    arguments.contains("pid=,comm=")
                        ? "\(100 + index) /usr/local/bin/claude\n"
                        : "\(100 + index) 01:00 claude\n"
                }.joined()
            }
        }
        system.environmentOf = { [running] pid in
            guard let sessions = running.value, sessions.indices.contains(Int(pid) - 100) else { return .processGone }

            return .read(sessions[Int(pid) - 100])
        }
        system.askStatusUsing = { [names, asked] configuration in
            let slot = configuration.credentialService
            asked.mutate { $0.append(slot) }

            return names.value[slot].map { loggedIn(as: $0) }
        }
        let copies = files.createCopies()
        system.copyForSignIn = { try copies.findForSignIn(after: $0) }
        system.currentCopy = { copies.current }

        return system
    }

    func createWatch() -> AutoSwitchWatch {
        let watch = AutoSwitchWatch(wakes: NotificationCenter())
        watch.renewals = renewals
        watch.knownHats = { [store] in store?.claudeHats ?? [] }
        watch.journaling = { _, _ in }
        watch.makeWorld = { [keychain, system, tokens, owners] _ in
            var world = UsageWorld.real(keychain: keychain.world(), system: system!.world())
            world.renew = { _, _ in .failed("not staged") }
            world.usage = { token in
                tokens.mutate { $0.append(token) }

                return .reading(UsageReading(
                    session: UsageWindow(
                        used: token == "live-b" ? 90 : 10,
                        limit: 100,
                        resetsAt: nil
                    ),
                    weekly: nil
                ))
            }
            world.profile = { token in owners.value[token] ?? .unreachable }
            world.log = { _, _ in }

            return world
        }
        watch.onAuthObservation = { _, _ in }
        watch.start(hats: { [unowned self] in getHats() })

        return watch
    }

    func getHats() -> AutoSwitchWatch.Hats {
        ClaudeDoors.hatsForUsage(store.accounts, live: desk.shown.identity.email)
    }

    func poll(_ watch: AutoSwitchWatch) {
        let landed = expectation(description: "a poll landed")
        landed.assertForOverFulfill = false
        watch.onReadings = { _ in landed.fulfill() }
        watch.poll(getHats(), from: .timer)
        wait(for: [landed], timeout: 10)
        watch.onReadings = { _ in return }
    }

    func wait(for condition: @escaping () -> Bool) {
        let met = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in condition() }, object: nil)
        wait(for: [met], timeout: 15)
    }

    func setLive(
        _ hat: Account,
        token: String,
        in slot: String
    ) {
        names.mutate { $0[slot] = hat.email }
        keychain.contents[slot] = credential(
            access: token,
            expiresAt: nil,
            refresh: "r-\(token)"
        )
    }

    func setTwoFolders() {
        setLive(
            a,
            token: "live-a",
            in: own
        )
        setLive(
            b,
            token: "live-b",
            in: other
        )
    }

    func says(_ hat: Account) -> ProfileFetch {
        .identity(TokenIdentity(
            email: hat.email,
            accountUUID: "number-\(hat.email)",
            organizationUUID: nil,
            organizationName: nil
        ))
    }
}
