import XCTest
@testable import Hats

final class JournalWithoutAddressesTests: XCTestCase {
    private static let mark = String(UUID().uuidString.prefix(8)).lowercased()

    private let first = "sam.first-\(mark)@ex.com"
    private let second = "sam.second-\(mark)@ex.com"
    private let organization = "Org \(mark)"
    private let code = "Ab3dEf6hIj9kLm2n_Op#Qr5sTu8vWx1yZa4b-Cd"
    private let liveSlot = CLIState.credentialService(environment: [:])
    private let firstLogin = credential(access: "one", expiresAt: 4_000_000_000_000, refresh: "one-r")
    private let secondLogin = credential(access: "two", expiresAt: 4_000_000_000_000, refresh: "two-r")

    private var home = URL(fileURLWithPath: "/")
    private var realErrors: Int32 = -1
    private var journal: URL { home.appendingPathComponent("journal.txt") }
    private var stateFile: URL { home.appendingPathComponent(".claude.json") }

    override func setUpWithError() throws {
        let override = ProcessInfo.processInfo.environment[StateDirectory.overrideName] ?? ""
        try XCTSkipIf(override.isEmpty, "the store and the sign-in write through StateDirectory")
        home = FileManager.default.temporaryDirectory.appendingPathComponent("hats-private-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        CLIState.forgetTheCLIConfiguration()
        startReadingTheJournal()
    }

    override func tearDown() {
        stopReadingTheJournal()
        CLIState.forgetTheCLIConfiguration()
        if home.path != "/" { try? FileManager.default.removeItem(at: home) }
    }

    private func startReadingTheJournal() {
        realErrors = dup(STDERR_FILENO)
        let file = open(journal.path, O_WRONLY | O_CREAT | O_APPEND, 0o600)
        dup2(file, STDERR_FILENO)
        close(file)
    }

    private func stopReadingTheJournal() {
        guard realErrors >= 0 else { return }
        dup2(realErrors, STDERR_FILENO)
        FileHandle.standardError.write(Data(getJournal().utf8))
        close(realErrors)
        realErrors = -1
    }

    private func getJournal() -> String { (try? String(contentsOf: journal, encoding: .utf8)) ?? "" }

    private func setTheName(_ email: String) throws {
        try JSONSerialization.data(withJSONObject: ["oauthAccount": ["emailAddress": email], "userID": email])
            .write(to: stateFile)
    }

    private func createStore(_ keychain: FakeKeychain) -> AccountStore {
        let system = FakeSystem(home: home.path)
        system.askStatus = { [stateFile] in
            let object = (try? Data(contentsOf: stateFile)).flatMap { try? JSONSerialization.jsonObject(with: $0) }
            let account = (object as? [String: Any])?["oauthAccount"] as? [String: Any]

            return (account?["emailAddress"] as? String).map { loggedIn(as: $0) }
        }

        return AccountStore(
            osAccount: "private-journal-test",
            keychain: keychain.world(),
            system: system.world(),
            fetchingTokenIdentity: { [first, second, organization] token in
                .identity(TokenIdentity(
                    email: token == "one" ? first : second,
                    accountUUID: token == "one"
                        ? "99999999-2222-3333-4444-555555555555"
                        : "11111111-2222-3333-4444-555555555555",
                    organizationUUID: nil,
                    organizationName: organization
                ))
            }
        )
    }

    private func signIn() throws {
        let run = SignInRun()
        let ended = expectation(description: "the sign-in ended")
        var hasAnswered = false
        run.changed = { [code] in
            guard $0.awaitsTheCode, !hasAnswered else { return }
            hasAnswered = true
            XCTAssertTrue(run.hasSent(code))
        }
        run.ended = { _ in ended.fulfill() }
        try run.start(SignInCommand(
            executable: "/bin/sh",
            arguments: [
                "-c",
                "echo \"for \(first)\"; echo '\(SignInTranscript.prompt) if prompted > '; read c; echo \"$c is wrong\"",
            ],
            environment: [:]
        ))
        wait(for: [ended], timeout: 10)
    }

    private func putOn(_ hat: Account, in store: AccountStore) throws -> Bool {
        try store.hasSwitched(
            to: hat.id,
            over: nil,
            meters: .unavailable,
            targetMeters: .unavailable
        )
    }

    private func pollAndRefuse(_ hat: Account, after refusal: Error) {
        let rig = PollRig(["a", "b"])
        rig.accounts[0].email = first
        rig.accounts[1].email = second
        rig.watch.journaling = { Journal.log($0, $1) }
        rig.slots.profiles["token-b"] = .identity(TokenIdentity(
            email: first,
            accountUUID: "11111111-2222-3333-4444-555555555555",
            organizationUUID: nil,
            organizationName: organization
        ))
        rig.poll()
        _ = rig.watch.setRefusal(of: "b", after: refusal)
    }

    private func getStateFiles() throws -> [URL] {
        let root = StateDirectory.url
        let names = try FileManager.default.subpathsOfDirectory(atPath: root.path)

        return names.filter { $0 != "accounts.json" }.map { root.appendingPathComponent($0) }
    }

    func testRealOperationsWithTwoHatsLeaveNoWholeAddress() throws {
        let keychain = FakeKeychain([liveSlot: firstLogin])
        try setTheName(first)
        let store = createStore(keychain)
        let one = try store.add(email: first, browser: nil)
        let two = try store.add(email: second, browser: nil)
        keychain.contents[Slot.parked(two.id)] = secondLogin
        store.noteStored(
            two.id,
            payload: CredentialPayload(raw: secondLogin),
            identity: CLIIdentity(oauthAccount: ["emailAddress": .string(second)], userID: second)
        )

        try signIn()
        XCTAssertTrue(try putOn(two, in: store))
        keychain.contents[Slot.parked(one.id)] = secondLogin
        var refusal: Error?
        XCTAssertThrowsError(try putOn(one, in: store)) { refusal = $0 }
        pollAndRefuse(two, after: try XCTUnwrap(refusal))
        store.noteAuthObservation(refused: [two.id], accepted: [])
        let hasTheProfile = XCTNSPredicateExpectation(
            predicate: NSPredicate { [unowned self] _, _ in self.getJournal().contains("identity.fromToken") },
            object: nil
        )
        wait(for: [hasTheProfile], timeout: 10)
        stopReadingTheJournal()

        let lines = getJournal().split(separator: "\n").map(String.init)
        for (operation, field) in [
            ("park.outgoing", "hat=\(one.shortNumber)"),
            ("activate.done", "hat=\(two.shortNumber)"),
            ("activate.done", "stampSaysHat=\(two.shortNumber)"),
            ("identity.fromToken", "hat=\(two.shortNumber)"),
            ("identity.fromToken", "tokenAccount=11111111 tokenOrg=hidden tokenSays=s…@ex.com"),
            ("auth.refused", "hat=\(two.shortNumber)"),
            ("usage.trouble", "s…@ex.com"),
            ("signIn.ended", "signedIn"),
        ] {
            let found = lines.filter { $0.contains(" \(operation) ") }
            XCTAssertTrue(found.contains { $0.contains(field) }, "\(operation) with \(field) in \(found)")
        }

        let files = try getStateFiles()
        XCTAssertTrue(try String(contentsOf: SignInLog.url, encoding: .utf8).contains("[code] is wrong"))
        for file in files + [journal] {
            let text = String(decoding: (try? Data(contentsOf: file)) ?? Data(), as: UTF8.self)
            for secret in [first, second, organization, code, one.id, two.id] {
                XCTAssertFalse(text.contains(secret), "\(secret) is in \(file.lastPathComponent)")
            }
        }
    }
}
