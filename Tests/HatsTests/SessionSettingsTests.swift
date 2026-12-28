import XCTest
@testable import Hats

final class SessionSettingsTests: XCTestCase {
    private static let folder = CLIState.configDirVariable
    private static let secureFolder = CLIState.secureStorageDirVariable

    private let alt = ["CLAUDE_CONFIG_DIR": "/tmp/alt"]
    private let other = ["CLAUDE_CONFIG_DIR": "/tmp/other"]
    private let wornEmail = "settings-worn@b.com"
    private let targetEmail = "settings-target@b.com"
    private let window = FakeSignInWindow()
    private let keychain = FakeKeychain()
    private var files: ClaudeCopyFiles!
    private var home = URL(fileURLWithPath: "/")

    override func setUpWithError() throws {
        let override = ProcessInfo.processInfo.environment[StateDirectory.overrideName] ?? ""
        try XCTSkipIf(override.isEmpty, "a sign-in writes accounts.json and its log through StateDirectory")
        forgetTheSessions()
        files = try ClaudeCopyFiles()
        home = files.folder.appendingPathComponent("home")
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
    }

    override func tearDown() {
        forgetTheSessions()
        files?.removeAll()
    }

    private func forgetTheSessions() {
        CLIState.forgetTheCLIConfiguration()
        RecentSessions.shared.forget()
    }

    private func createSystem(own: [String: String] = [:], sessions: [[String: String]]) -> FakeSystem {
        let system = FakeSystem(home: home.path)
        system.variables = own.merging(["PATH": "/usr/bin:/bin", "KEPT": "of-hats"]) { value, _ in value }
        system.trusts = { _ in true }
        system.table = { arguments in
            sessions.indices.map { index in
                arguments.contains("pid=,comm=")
                    ? "\(100 + index) /usr/local/bin/claude\n"
                    : "\(100 + index) 01:00 claude\n"
            }.joined()
        }
        system.environmentOf = { .read(sessions[Int($0) - 100].merging(["ANTHROPIC_API_KEY": "of-the-session"]) { value, _ in value }) }
        files.ownEnvironment = system.variables
        let copies = files.createCopies()
        system.copyForSignIn = { try copies.findForSignIn(after: $0) }
        system.currentCopy = { copies.current }

        return system
    }

    private func createStore(_ system: FakeSystem) -> AccountStore {
        AccountStore(
            osAccount: "session-settings-test",
            keychain: keychain.world(),
            system: system.world(),
            index: home.appendingPathComponent("accounts.json"),
            fetchingTokenIdentity: OfflineProfile.fetch
        )
    }

    private func wait(for condition: @escaping () -> Bool) {
        let met = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in condition() }, object: nil)
        wait(for: [met], timeout: 15)
    }

    private func getStatusEnvironment(own: [String: String], sessions: [[String: String]]) throws -> [String: String] {
        forgetTheSessions()
        let dump = files.folder.appendingPathComponent("status-environment")
        try files.add("local", ClaudeCopyFiles.working(
            "2.1.354",
            status: "/usr/bin/env > '\(dump.path)'; echo '{\"loggedIn\": true, \"email\": \"a@b.com\"}'"
        ))
        let system = createSystem(own: own, sessions: sessions)
        let status = CLI.getStatus(from: files.createCopies(), using: nil, world: system.world())
        XCTAssertEqual(status?.email, "a@b.com")

        return try String(contentsOf: dump, encoding: .utf8).split(separator: "\n").reduce(into: [:]) { read, line in
            let pair = line.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false).map(String.init)
            if pair.count == 2 { read[pair[0]] = pair[1] }
        }
    }

    private func getLoginEnvironment(own: [String: String], sessions: [[String: String]]) throws -> [String: String] {
        forgetTheSessions()
        try files.add("local", ClaudeCopyFiles.working("2.1.354"))
        let store = createStore(createSystem(own: own, sessions: sessions))
        let hat = try store.claudeHats.first ?? store.add(email: targetEmail, browser: .safari)

        return try store.beginLogin(hat.id).environment
    }

    private func check(
        own: [String: String],
        sessions: [[String: String]],
        expecting expected: [String: String],
        line: UInt = #line
    ) throws {
        let environments = [
            "auth status": try getStatusEnvironment(own: own, sessions: sessions),
            "auth login": try getLoginEnvironment(own: own, sessions: sessions),
        ]
        for (command, environment) in environments {
            XCTAssertEqual(environment.filter { CLIState.configKeys.contains($0.key) }, expected, command, line: line)
            XCTAssertEqual(environment["KEPT"], "of-hats", command, line: line)
            XCTAssertNil(environment["ANTHROPIC_API_KEY"], "a key of the session is not taken: \(command)", line: line)
            XCTAssertEqual(environment["PATH"]?.hasSuffix("/local:/usr/bin:/bin"), true, command, line: line)
        }
        XCTAssertNotNil(environments["auth login"]?["BROWSER"], line: line)
    }

    func testWithoutSessionsClaudeGetsTheEnvironmentOfHats() throws {
        let own = [Self.folder: "/own"]

        try check(own: own, sessions: [], expecting: own)
        try check(own: [:], sessions: [], expecting: [:])
        try check(own: [Self.secureFolder: ""], sessions: [], expecting: [Self.secureFolder: ""])
    }

    func testClaudeGetsTheFolderOfTheSession() throws {
        try check(own: [:], sessions: [alt], expecting: alt)
    }

    func testAVariableTheSessionDoesNotHaveIsRemoved() throws {
        try check(
            own: [Self.folder: "/own", Self.secureFolder: "/own-secure", CLIState.customOAuthVariable: "https://own"],
            sessions: [[:]],
            expecting: [:]
        )
    }

    func testAnEmptySecureFolderIsPassedEmpty() throws {
        let session = [Self.folder: "/tmp/alt", Self.secureFolder: ""]

        try check(own: [:], sessions: [session], expecting: session)
    }

    func testWhenSessionsDisagreeTheNameIsAskedWithTheEnvironmentOfHats() throws {
        let environment = try getStatusEnvironment(own: [Self.folder: "/own"], sessions: [alt, other])

        XCTAssertEqual(environment[Self.folder], "/own")
    }

    func testTheNameIsAskedWithTheConfigurationTheCallerKnows() throws {
        let system = createSystem(sessions: [other])
        let known = CLIConfiguration(variables: alt, source: .liveCLI, home: home.path)
        try files.add("local", ClaudeCopyFiles.working(
            "2.1.354",
            status: "echo \"{\\\"loggedIn\\\": true, \\\"email\\\": \\\"$CLAUDE_CONFIG_DIR\\\"}\""
        ))

        XCTAssertEqual(CLI.getStatus(from: files.createCopies(), using: known, world: system.world())?.email, "/tmp/alt")
    }

    func testWhenSessionsDisagreeTheLoginDoesNotStart() throws {
        try files.add("local", ClaudeCopyFiles.working("2.1.354", login: "exec cat"))
        let store = createStore(createSystem(sessions: [alt, other]))
        let hat = try store.add(email: targetEmail, browser: .safari)
        let flow = LoginFlow(store: store, window: window)
        flow.journaling = { _, _ in }

        XCTAssertThrowsError(try flow.begin(hat.id, expecting: hat.email)) {
            guard case .liveCLIsDisagree(let homes) = $0 as? CLIStateError else { return XCTFail("\($0)") }
            XCTAssertEqual(homes, ["/tmp/alt", "/tmp/other"])
        }
        XCTAssertFalse(flow.inFlight.isInFlight)
        XCTAssertFalse(window.isOpen)
    }

    func testTheSecondCopyGetsTheFolderOfTheSessionAndTheWatchLooksThere() throws {
        try files.add("homebrew", ClaudeCopyFiles.working("2.1.355", login: "exit 127"))
        let second = try files.add("local", ClaudeCopyFiles.working("2.1.354", login: "exec cat"))
        let store = createStore(createSystem(own: [Self.folder: "/own"], sessions: [alt]))
        let hat = try store.add(email: targetEmail, browser: .safari)
        let watched = Locked<[String]>([])
        let watchWorld = LoginWatchWorld(
            identity: { .loggedOut },
            slot: { slot in
                watched.mutate { $0.append(slot) }
                return .empty
            },
            resolvedSlot: { nil },
            isDone: { false },
            signInRunning: { true },
            loginInFlight: { true }
        )
        let flow = LoginFlow(store: store, world: watchWorld, window: window)
        flow.journaling = { _, _ in }

        try flow.begin(hat.id, expecting: hat.email)
        wait { flow.inFlight.attempt?.command.executable == second && !watched.value.isEmpty }

        let environment = try XCTUnwrap(flow.inFlight.attempt?.command.environment)
        XCTAssertEqual(environment[Self.folder], "/tmp/alt")
        XCTAssertEqual(
            Set(watched.value),
            [CLIState.credentialService(environment: environment)],
            "the watch looks at the item the started claude writes"
        )
        flow.generations.standDown(flow.generations.dutyHolder)
        flow.cancelTheSignIn()
        wait { !self.window.isOpen }
    }

    func testTheLiveLoginOfTheSessionIsStoredBeforeTheLoginOfAnotherHat() throws {
        try files.add("local", ClaudeCopyFiles.working("2.1.354"))
        let live = credential(access: "live-of-a", expiresAt: 1_800_000_000_000, refresh: "live-r")
        let slot = CLIState.credentialService(environment: alt)
        let system = createSystem(sessions: [alt])
        system.askStatusUsing = { [alt, wornEmail] in loggedIn(as: $0?.variables == alt ? wornEmail : "own-folder@b.com") }
        let store = createStore(system)
        let worn = try store.add(email: wornEmail, browser: nil)
        let target = try store.add(email: targetEmail, browser: .safari)
        keychain.contents = [slot: live]

        _ = try store.beginLogin(target.id)

        XCTAssertEqual(keychain.contents[Slot.parked(worn.id)], live)
        XCTAssertEqual(keychain.contents[slot], live, "the live item is left alone")
        XCTAssertNil(keychain.contents[Slot.parked(target.id)])
    }

    func testTheOwnerOfTheLiveLoginIsAskedWithTheConfigurationOfTheLogin() throws {
        let system = createSystem(sessions: [])
        let loggedOut = CLI.Status(loggedIn: false, email: nil, orgName: nil, subscriptionType: nil, authMethod: nil)
        system.askStatusUsing = { [alt, wornEmail] in $0?.variables == alt ? loggedIn(as: wornEmail) : loggedOut }
        let store = createStore(system)
        let worn = try store.add(email: wornEmail, browser: nil)
        let target = try store.add(email: targetEmail, browser: .safari)
        let configuration = CLIConfiguration(variables: alt, source: .liveCLI, home: home.path)
        let live = credential(access: "live-of-a", expiresAt: 1_800_000_000_000, refresh: "live-r")
        keychain.contents = [
            configuration.credentialService: live,
            Slot.parked(worn.id): credential(access: "older", expiresAt: 1_700_000_000_000, refresh: "live-r"),
        ]

        try store.parkTheLiveLoginBeforeSigningIn(target, using: configuration)

        XCTAssertEqual(
            keychain.contents[Slot.parked(worn.id)],
            live,
            "the session ended meanwhile, and the item and the name still belong to one configuration"
        )
    }

    func testALiveLoginOfTheSessionThatCannotBeReadLetsTheLoginGo() throws {
        try files.add("local", ClaudeCopyFiles.working("2.1.354"))
        let system = createSystem(sessions: [alt])
        system.status = loggedIn(as: wornEmail)
        let store = createStore(system)
        _ = try store.add(email: wornEmail, browser: nil)
        let target = try store.add(email: targetEmail, browser: .safari)
        keychain.readFailures = [CLIState.credentialService(environment: alt)]

        XCTAssertNoThrow(try store.beginLogin(target.id))
        XCTAssertTrue(keychain.writes.isEmpty)
    }

    func testTheItemsToCheckAreThoseOfEverySession() {
        let own = [Self.folder: "/own"]
        for (sessions, expected) in [
            ([], [own]),
            ([alt], [alt]),
            ([alt, other], [alt, other]),
        ] {
            forgetTheSessions()
            XCTAssertEqual(
                CLIState.credentialServicesRemembered(world: createSystem(own: own, sessions: sessions).world()),
                expected.map { CLIState.credentialService(environment: $0) }.sorted()
            )
        }
        forgetTheSessions()
        let unread = createSystem(own: own, sessions: [])
        unread.table = { _ in nil }
        XCTAssertNil(CLIState.credentialServicesRemembered(world: unread.world()))
    }

    func testTheRealUsageWorldTakesTheItemsOfTheRememberedSessions() {
        XCTAssertThrowsError(try CLIState.configurationNow(world: createSystem(sessions: [alt, other]).world()))

        XCTAssertEqual(
            UsageWorld.real(keychain: keychain.world()).sessionSlots(),
            [alt, other].map { CLIState.credentialService(environment: $0) }.sorted()
        )
    }
}
