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
    private let running = Locked<[[String: String]]>([])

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
        running.value = sessions
        let system = FakeSystem(home: home.path)
        system.variables = own.merging(["PATH": "/usr/bin:/bin", "KEPT": "of-hats"]) { value, _ in value }
        system.trusts = { _ in true }
        system.table = { [running] arguments in
            running.value.indices.map { index in
                arguments.contains("pid=,comm=")
                    ? "\(100 + index) /usr/local/bin/claude\n"
                    : "\(100 + index) 01:00 claude\n"
            }.joined()
        }
        system.environmentOf = { [running] in
            let sessions = running.value
            let index = Int($0) - 100
            guard sessions.indices.contains(index) else { return .processGone }

            return .read(sessions[index].merging(["ANTHROPIC_API_KEY": "of-the-session"]) { value, _ in value })
        }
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
        let copies = files.createCopies()
        system.askStatusUsing = { CLI.findStatus(from: copies, using: $0) }
        let store = createStore(system)
        XCTAssertEqual(
            store.getShownLogin(using: store.findConfiguration(), knowing: .unknown).identity,
            .account("a@b.com")
        )

        return try String(contentsOf: dump, encoding: .utf8).split(separator: "\n").reduce(into: [:]) { read, line in
            let pair = line.split(
                separator: "=",
                maxSplits: 1,
                omittingEmptySubsequences: false
            ).map(String.init)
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
            XCTAssertEqual(
                environment.filter { CLIState.configKeys.contains($0.key) },
                expected,
                command,
                line: line
            )
            XCTAssertEqual(
                environment["KEPT"],
                "of-hats",
                command,
                line: line
            )
            XCTAssertNil(
                environment["ANTHROPIC_API_KEY"],
                "a key of the session is not taken: \(command)",
                line: line
            )
            XCTAssertEqual(
                environment["PATH"]?.hasSuffix("/local:/usr/bin:/bin"),
                true,
                command,
                line: line
            )
        }
        XCTAssertNotNil(environments["auth login"]?["BROWSER"], line: line)
    }

    func testWithoutSessionsClaudeGetsTheEnvironmentOfHats() throws {
        let own = [Self.folder: "/own"]

        try check(
            own: own,
            sessions: [],
            expecting: own
        )
        try check(
            own: [:],
            sessions: [],
            expecting: [:]
        )
        try check(
            own: [Self.secureFolder: ""],
            sessions: [],
            expecting: [Self.secureFolder: ""]
        )
    }

    func testClaudeGetsTheFolderOfTheSession() throws {
        try check(
            own: [:],
            sessions: [alt],
            expecting: alt
        )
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

        try check(
            own: [:],
            sessions: [session],
            expecting: session
        )
    }

    func testWhenSessionsDisagreeTheNameIsAskedWithTheEnvironmentOfHats() throws {
        let environment = try getStatusEnvironment(own: [Self.folder: "/own"], sessions: [alt, other])

        XCTAssertEqual(environment[Self.folder], "/own")

        let relative = try getStatusEnvironment(own: [Self.folder: "relative"], sessions: [alt, other])
        XCTAssertNil(relative[Self.folder])
    }

    func testAFolderThatIsNotAFullPathIsNotPassed() throws {
        for (own, sessions) in [([Self.folder: "/own"], [[Self.folder: "relative"]]), ([Self.folder: "relative"], [])] {
            try check(
                own: own,
                sessions: sessions,
                expecting: [:]
            )
        }
    }

    private func nameEachFolder(
        _ system: FakeSystem,
        alt named: String,
        own: String
    ) -> Locked<[[String: String]]> {
        let asked = Locked<[[String: String]]>([])
        system.askStatusUsing = { [alt] configuration in
            asked.mutate { $0.append(configuration.variables) }
            return loggedIn(as: configuration.variables == alt ? named : own)
        }

        return asked
    }

    private func writeTheAccountFile() throws {
        try Data("{}".utf8).write(to: home.appendingPathComponent(".claude.json"))
    }

    private func getWornHats(_ store: AccountStore, named identity: LiveIdentity) -> [String] {
        ClaudeDoors.hatsForUsage(store.accounts, live: identity.email).filter(\.isWearing).map(\.id)
    }

    func testAfterASessionQuitTheNameAndTheItemComeFromOneFolder() throws {
        try writeTheAccountFile()
        let system = createSystem(sessions: [alt])
        let asked = nameEachFolder(
            system,
            alt: targetEmail,
            own: wornEmail
        )
        let store = createStore(system)
        let worn = try store.add(email: wornEmail, browser: nil)
        let target = try store.add(email: targetEmail, browser: nil)
        let live = credential(expiresAt: 1_800_000_000_000)
        keychain.contents = [CLIState.credentialService(environment: [:]): live]
        XCTAssertEqual(
            try store.findConfiguration().get().variables,
            alt,
            "the session is remembered"
        )
        running.value = []

        let sync = store.getSync(
            using: store.findConfiguration(),
            knowing: .read(.account(targetEmail), using: CLIConfiguration(
                variables: alt,
                source: .liveCLI,
                home: home.path
            )),
            claiming: .noWatch,
            activating: true
        )

        XCTAssertEqual(sync.shown.identity, .account(wornEmail))
        XCTAssertEqual(try sync.outcome.get(), .reconciled(account: wornEmail, changed: true))
        XCTAssertEqual(asked.value, [[:]])
        XCTAssertEqual(keychain.contents[Slot.parked(worn.id)], live)
        XCTAssertNil(keychain.contents[Slot.parked(target.id)], "the login of one hat is not stored under another")
        XCTAssertEqual(store.activeID, worn.id)
    }

    func testWithoutTheListOfSessionsTheKnownNameStays() throws {
        let system = createSystem(sessions: [])
        let asked = nameEachFolder(
            system,
            alt: targetEmail,
            own: targetEmail
        )
        let store = createStore(system)
        let worn = try store.add(email: wornEmail, browser: nil)
        _ = try store.add(email: targetEmail, browser: nil)
        system.table = { _ in nil }

        let own = CLIState.getOwnConfiguration(world: system.world())
        let rows: [(ShownLogin, [String])] = [
            (.read(.account(wornEmail), using: own), [worn.id]),
            (.unknown, []),
        ]
        for (known, expected) in rows {
            let sync = store.getSync(
                using: store.findConfiguration(),
                knowing: known,
                claiming: .noWatch,
            activating: true
            )

            XCTAssertEqual(sync.shown, known)
            XCTAssertEqual(getWornHats(store, named: sync.shown.identity), expected)
            XCTAssertThrowsError(try sync.outcome.get()) {
                guard case .liveSessionsUnreadable = $0 as? CLIStateError else { return XCTFail("\($0)") }
            }
        }
        XCTAssertEqual(
            asked.value,
            [],
            "claude is not asked in a folder nobody chose"
        )
        XCTAssertTrue(keychain.writes.isEmpty)
    }

    func testNoAnswerFromClaudeItselfMakesTheNameUnknown() throws {
        let system = createSystem(sessions: [])
        system.askStatusUsing = { _ in nil }
        let store = createStore(system)
        let known = ShownLogin.read(.account(wornEmail), using: try store.findConfiguration().get())

        XCTAssertEqual(
            store.getShownLogin(using: store.findConfiguration(), knowing: known).identity,
            .unreadable
        )
    }

    func testAnAddedHatIsCheckedAndStoredWithOneConfiguration() throws {
        let folder = home.appendingPathComponent("alt")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data("{}".utf8).write(to: folder.appendingPathComponent(".claude.json"))
        let system = createSystem(sessions: [])
        let configuration = CLIConfiguration(
            variables: [Self.folder: folder.path],
            source: .liveCLI,
            home: home.path
        )
        system.askStatusUsing = { [targetEmail] in
            loggedIn(as: $0 == configuration ? targetEmail : "own-folder@b.com")
        }
        let store = createStore(system)
        let live = credential(expiresAt: 1_800_000_000_000)
        keychain.contents = [configuration.credentialService: live]

        XCTAssertTrue(try store.canStoreTheLiveLogin(for: targetEmail, using: configuration))
        let hat = try store.add(email: targetEmail, browser: nil)
        try store.atOnce { try store.capture(into: hat.id, using: configuration) }

        XCTAssertEqual(keychain.contents[Slot.parked(hat.id)], live)
        XCTAssertTrue(system.processTables.isEmpty, "none of them looks for a configuration of its own")
    }

    func testASwitchAsksForTheNameInTheFolderOfItsItemOnly() throws {
        let folder = home.appendingPathComponent("alt")
        let session = [Self.folder: folder.path]
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data("{}".utf8).write(to: folder.appendingPathComponent(".claude.json"))
        let system = createSystem(sessions: [session])
        let asked = Locked<[[String: String]]>([])
        system.askStatusUsing = { [running, wornEmail] configuration in
            asked.mutate { $0.append(configuration.variables) }
            running.value = []
            CLIState.forgetTheCLIConfiguration()
            RecentSessions.shared.forget()
            return loggedIn(as: configuration.variables == session ? wornEmail : "own-folder@b.com")
        }
        let store = createStore(system)
        let worn = try store.add(email: wornEmail, browser: nil)
        let target = try store.add(email: targetEmail, browser: nil)
        let incoming = credential(
            access: "incoming",
            expiresAt: 1_800_000_000_000,
            refresh: "incoming-r"
        )
        let live = credential(
            access: "live",
            expiresAt: 1_800_000_000_000,
            refresh: "live-r"
        )
        let slot = CLIState.credentialService(environment: session)
        keychain.contents = [slot: live, Slot.parked(target.id): incoming]
        store.noteStored(
            target.id,
            payload: CredentialPayload(raw: incoming),
            identity: CLIIdentity(oauthAccount: ["emailAddress": .string(targetEmail)], userID: "target")
        )

        XCTAssertTrue(try store.hasSwitched(
            to: target.id,
            insteadOf: worn.id,
            meters: .unavailable,
            targetMeters: .unavailable
        ))

        XCTAssertEqual(keychain.contents[slot], incoming)
        XCTAssertEqual(keychain.contents[Slot.parked(worn.id)], live)
        XCTAssertEqual(
            asked.value.count,
            1,
            "the stated name; the second look and the line of the journal read the file of the folder"
        )
        XCTAssertEqual(Set(asked.value), [session])
    }

    func testTheSecondCopyOfTheQuestionAboutTheNameGetsAllThreeVariables() throws {
        let session = [
            Self.folder: "/tmp/alt",
            Self.secureFolder: "/tmp/secure ",
            CLIState.customOAuthVariable: "https://oauth.example",
        ]
        let own = [
            Self.folder: "/own",
            Self.secureFolder: "/own-secure",
        ]
        try files.add("homebrew", ClaudeCopyFiles.working("2.1.355", status: "exit 127"))

        let environment = try getStatusEnvironment(own: own, sessions: [session])

        XCTAssertEqual(environment.filter { CLIState.configKeys.contains($0.key) }, session)
    }

    func testWhenSessionsDisagreeTheLoginDoesNotStart() throws {
        try files.add("local", ClaudeCopyFiles.working("2.1.354", login: "exec cat"))
        let store = createStore(createSystem(sessions: [alt, other]))
        let hat = try store.add(email: targetEmail, browser: .safari)
        let flow = LoginFlow(store: store, window: window, processFile: nil)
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
            identity: { _ in .loggedOut },
            slot: { slot in
                watched.mutate { $0.append(slot) }
                return .empty
            },
            isDone: { false },
            signInRunning: { true },
            loginInFlight: { true }
        )
        let flow = LoginFlow(
            store: store,
            world: watchWorld,
            window: window,
            processFile: nil
        )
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
        let live = credential(
            access: "live-of-a",
            expiresAt: 1_800_000_000_000,
            refresh: "live-r"
        )
        let slot = CLIState.credentialService(environment: alt)
        let system = createSystem(sessions: [alt])
        system.askStatusUsing = { [alt, wornEmail] in loggedIn(as: $0.variables == alt ? wornEmail : "own-folder@b.com") }
        let store = createStore(system)
        let worn = try store.add(email: wornEmail, browser: nil)
        let target = try store.add(email: targetEmail, browser: .safari)
        keychain.contents = [slot: live]

        _ = try store.beginLogin(target.id)

        XCTAssertEqual(keychain.contents[Slot.parked(worn.id)], live)
        XCTAssertEqual(
            keychain.contents[slot],
            live,
            "the live item is left alone"
        )
        XCTAssertNil(keychain.contents[Slot.parked(target.id)])
    }

    func testTheOwnerOfTheLiveLoginIsAskedWithTheConfigurationOfTheLogin() throws {
        let system = createSystem(sessions: [])
        let loggedOut = CLI.Status(
            loggedIn: false,
            email: nil,
            orgName: nil,
            subscriptionType: nil,
            authMethod: nil
        )
        system.askStatusUsing = { [alt, wornEmail] in $0.variables == alt ? loggedIn(as: wornEmail) : loggedOut }
        let store = createStore(system)
        let worn = try store.add(email: wornEmail, browser: nil)
        let target = try store.add(email: targetEmail, browser: .safari)
        let configuration = CLIConfiguration(
            variables: alt,
            source: .liveCLI,
            home: home.path
        )
        let live = credential(
            access: "live-of-a",
            expiresAt: 1_800_000_000_000,
            refresh: "live-r"
        )
        keychain.contents = [
            configuration.credentialService: live,
            Slot.parked(worn.id): credential(
                access: "older",
                expiresAt: 1_700_000_000_000,
                refresh: "live-r"
            ),
        ]

        try store.atOnce { try store.parkTheLiveLoginBeforeSigningIn(target, using: configuration) }

        XCTAssertEqual(
            keychain.contents[Slot.parked(worn.id)],
            live,
            "the session ended meanwhile, and the item and the name still belong to one configuration"
        )
    }

    func testTheSecondLookAtADoubtfulOwnerUsesTheConfigurationOfTheLogin() throws {
        let system = createSystem(sessions: [])
        system.askStatusUsing = { [alt, wornEmail] in loggedIn(as: $0.variables == alt ? wornEmail : "own-folder@b.com") }
        let store = createStore(system)
        let worn = try store.add(email: wornEmail, browser: nil)
        let target = try store.add(email: targetEmail, browser: .safari)
        let configuration = CLIConfiguration(
            variables: alt,
            source: .liveCLI,
            home: home.path
        )
        let live = credential(
            access: "live-of-a",
            expiresAt: 1_800_000_000_000,
            refresh: "live-r"
        )
        keychain.contents = [configuration.credentialService: live]

        XCTAssertNoThrow(try store.atOnce { try store.parkTheLiveLoginBeforeSigningIn(target, using: configuration) })

        XCTAssertEqual(keychain.contents[Slot.parked(worn.id)], live)
    }

    private func checkTheLoginIsNoticed(
        startedIn started: [String: String],
        sessions: [[String: String]],
        then later: [[String: String]],
        line: UInt = #line
    ) throws {
        try files.add("local", ClaudeCopyFiles.working("2.1.354", login: "exec cat"))
        let system = createSystem(sessions: sessions)
        let hasSignedIn = Locked(false)
        system.askStatusUsing = { [wornEmail, targetEmail] in
            guard $0.variables == started else { return loggedIn(as: "elsewhere@b.com") }
            return loggedIn(as: hasSignedIn.value ? targetEmail : wornEmail)
        }
        let store = createStore(system)
        let hat = try store.add(email: targetEmail, browser: .safari)
        let folder = CLIState.namedFileDirectory(environment: started, home: home.path)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data("{}".utf8).write(to: folder.appendingPathComponent(".claude.json"))
        let flow = LoginFlow(store: store, window: window, processFile: nil)
        flow.journaling = { _, _ in }
        flow.syncWithWorld = { _, claim, configuration, done in
            guard let claim = claim(), let outcome = try? store.reconcileWithLiveLogin(
                observing: store.getLiveIdentity(using: configuration),
                claiming: claim,
                using: configuration,
                activating: true
            ), case .reconciled(let account, _) = outcome else { return done(nil) }
            done(account)
        }
        var isSettled = false
        flow.signInSettled = { isSettled = true }

        try flow.begin(hat.id, expecting: hat.email)
        let new = credential(
            access: "new",
            expiresAt: 1_800_000_000_000,
            refresh: "new-r"
        )
        running.value = later
        forgetTheSessions()
        keychain.contents[CLIState.credentialService(environment: started)] = new
        hasSignedIn.value = true
        wait { isSettled }

        XCTAssertEqual(
            keychain.contents[Slot.parked(hat.id)],
            new,
            line: line
        )
        flow.generations.standDown(flow.generations.dutyHolder)
        flow.cancelTheSignIn()
        wait { !self.window.isOpen }
    }

    func testALoginIsNoticedAfterItsSessionEnded() throws {
        let session = [Self.folder: home.appendingPathComponent("alt").path]

        try checkTheLoginIsNoticed(
            startedIn: session,
            sessions: [session],
            then: []
        )
    }

    func testALoginBegunWithoutSessionsIsNoticedWhenASessionInAnotherFolderStarts() throws {
        try checkTheLoginIsNoticed(
            startedIn: [:],
            sessions: [],
            then: [alt]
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
            ([alt], [alt, own]),
            ([alt, other], [alt, other, own]),
        ] {
            forgetTheSessions()
            XCTAssertEqual(
                CLIState.findCredentialServices(world: createSystem(own: own, sessions: sessions).world()),
                expected.map { CLIState.credentialService(environment: $0) }.sorted()
            )
        }
        forgetTheSessions()
        let unread = createSystem(own: own, sessions: [])
        unread.table = { _ in nil }
        XCTAssertNil(CLIState.findCredentialServices(world: unread.world()))
    }

    func testAServiceCommandChoosesNoFolderButItsItemIsChecked() throws {
        let system = createSystem(sessions: [alt, other])
        let table = system.table
        system.table = { table($0)?.replacingOccurrences(of: "101 01:00 claude", with: "101 01:00 claude plugin list") }
        system.argumentsOf = { $0 == 101 ? ["claude", "plugin", "list"] : nil }
        forgetTheSessions()

        let expected = CLIState.credentialService(environment: alt)
        XCTAssertEqual(try CLIState.configurationNow(world: system.world()).credentialService, expected)
        XCTAssertEqual(try CLIState.configurationRemembered(world: system.world()).credentialService, expected)
        XCTAssertEqual(
            CLIState.findCredentialServices(world: system.world()),
            [alt, other, [:]].map { CLIState.credentialService(environment: $0) }.sorted(),
            "claude plugin list may renew the login of its folder"
        )
        XCTAssertEqual(try CLIState.configurationRemembered(world: system.world()).credentialService, expected)
    }

    func testTheItemOfACommandThatHatsStartedIsCheckedToo() {
        let system = createSystem(sessions: [alt])
        system.startedByHats = { $0 == 100 }

        XCTAssertEqual(
            CLIState.findCredentialServices(world: system.world()),
            [alt, [:]].map { CLIState.credentialService(environment: $0) }.sorted(),
            "claude plugin list of Hats may renew the login of that folder"
        )
    }

    func testTheCheckBeforeARenewalRenewsTheRememberedFolder() throws {
        let system = createSystem(sessions: [alt])
        XCTAssertNotNil(try? CLIState.configurationNow(world: system.world()))
        running.value = [other]

        _ = CLIState.findCredentialServices(world: system.world())

        XCTAssertEqual(
            try CLIState.configurationRemembered(world: system.world()).credentialService,
            CLIState.credentialService(environment: other)
        )
    }

    func testARenewalListsTheSessionsAnewEachTime() {
        let world = UsageWorld.real(keychain: keychain.world(), system: createSystem(sessions: [alt]).world())
        for sessions in [[alt], [other]] {
            running.value = sessions

            XCTAssertEqual(
                world.sessionSlots(),
                (sessions + [[:]]).map { CLIState.credentialService(environment: $0) }.sorted(),
                "a list remembered from before would miss the session that has just started"
            )
        }
    }
}
