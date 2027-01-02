import XCTest
@testable import Hats

class WornLoginCase: ShownLoginCase {
    var c: Account!
    var watch: AutoSwitchWatch!
    var settings = AppSettings()
    let clock = Locked(Date())
    var journal: [(String, [String: String])] = []
    var answers = true
    var said: [(String, String)] = []
    var now: Date {
        get { clock.value }
        set { clock.value = newValue }
    }
    let day: TimeInterval = 24 * 3600
    let utc = TimeZone(identifier: "UTC")!

    override func setUpWithError() throws {
        try super.setUpWithError()
        now = Date()
        system.askStatusUsing = { [weak self, names, asked] configuration in
            let slot = configuration.credentialService
            asked.mutate { $0.append(slot) }
            guard self?.answers == true else { return nil }

            return names.value[slot].map { loggedIn(as: $0) }
                ?? CLI.Status(loggedIn: false, email: nil, orgName: nil, subscriptionType: nil, authMethod: nil)
        }
        c = try store.add(email: "c@b.com", browser: .safari)
        settings.autoSwitch.isOn = true
        settings.autoSwitch.order = [b.id, c.id]
        store.findRememberedLogin = { [unowned self] in settings.wornLogin }
        startTheWatch()
    }

    func startTheWatch() {
        watch = createWatch()
        watch.silence = keychain.silence
        let makeWorld = watch.makeWorld
        watch.makeWorld = { [clock] in
            var world = makeWorld($0)
            world.now = { clock.value }

            return world
        }
        watch.rememberedLogin = { [unowned self] in settings.wornLogin }
        desk.attach(to: watch)
    }

    override func tearDown() {
        watch?.stop()
        super.tearDown()
    }

    func login(
        _ name: String,
        endsIn seconds: TimeInterval?,
        accessEndsIn: TimeInterval = 3600,
        services: [String] = []
    ) throws -> Data {
        let data = credential(
            access: name,
            expiresAt: milliseconds(Date().addingTimeInterval(accessEndsIn)).rounded(),
            refresh: "r-\(name)",
            refreshExpiresAt: seconds.map { milliseconds(Date().addingTimeInterval($0)).rounded() }
        )
        guard !services.isEmpty else { return data }
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        object["mcpOAuth"] = Dictionary(uniqueKeysWithValues: services.map { ($0, ["accessToken": "s"]) })

        return try JSONSerialization.data(withJSONObject: object)
    }

    func emptied(services: [String] = []) throws -> Data {
        try JSONSerialization.data(withJSONObject: [
            "claudeAiOauth": ["accessToken": "", "refreshToken": "", "expiresAt": 0],
            "mcpOAuth": Dictionary(uniqueKeysWithValues: services.map { ($0, ["accessToken": "s"]) }),
        ])
    }

    func park(_ hat: Account, _ login: Data) {
        keychain.contents[Slot.parked(hat.id)] = login
        store.noteStored(hat.id, payload: CredentialPayload(raw: login), identity: nil)
    }

    func wearA(endsIn seconds: TimeInterval?) throws {
        names.mutate { $0[own] = a.email }
        keychain.contents[own] = try login("live-a", endsIn: seconds)
        park(a, try login("stored-a", endsIn: seconds, accessEndsIn: -60))
        desk.syncWithTheCurrentConfiguration(reportingErrors: false)
        XCTAssertEqual(store.activeID, a.id)
        land()
    }

    func erase(services: [String] = []) throws {
        keychain.contents[own] = try emptied(services: services)
        names.mutate { $0[own] = nil }
    }

    func openTheMenu() {
        desk.syncWithTheCurrentConfiguration(reportingErrors: false)
    }

    func land() {
        poll(watch)
        flow.noteAPoll()
    }

    var flow: LoginEndFlow {
        LoginEndFlow(
            seen: { [unowned self] in watch.liveLogin },
            worn: { [unowned self] in getHats().first(where: \.isWearing)?.id },
            active: { [unowned self] in store.activeID },
            hats: { [unowned self] in store.claudeHats },
            withoutALogin: { [unowned self] in watch.hatsWithoutALoginOfTheirOwn },
            read: { [unowned self] in try store.keychain.read($0.credentialService) },
            settings: { [unowned self] in settings },
            change: { [unowned self] in $0(&settings) },
            post: { [unowned self] in said.append(($0, $1)) },
            journaling: { [unowned self] in journal.append(($0, $1)) },
            now: { [unowned self] in now }
        )
    }

    func tell() { flow.tell(flow.confirm(decide().warning, isStillEnded: flow.isStillGone), notifies: true) }

    var snapshot: HatsSnapshot {
        var snapshot = HatsSnapshot(settings: settings)
        snapshot.rows = ClaudeDoors.claudeRows(store.accounts, live: desk.shown.identity.email) { hat, isWearing in
            HatRowState(
                hat: isWearing ? hat.withTheEndOfTheLiveLogin(settings.wornLogin) : hat,
                isWearing: isWearing,
                usage: watch.readings[hat.id],
                usageTrouble: watch.troubles[hat.id]
            )
        }

        return snapshot
    }

    func getWorld() -> AutoSwitchWorld {
        AutoSwitchWorld.of(snapshot: snapshot, watch: watch, from: .aPollLanded)
            .after(flow.findEnded())
    }

    func decide() -> (outcome: AutoSwitchOutcome, warning: AutoSwitchWarning?) {
        let world = getWorld()
        let outcome = AutoSwitchEngine.outcome(policy: settings.autoSwitch, world: world, now: now)
        let holding = AutoSwitchEngine.reasonForHolding(policy: settings.autoSwitch, world: world, at: now)
        let warning = AutoSwitchWarning.whileTheEndedHatStays(
            settings.autoSwitch,
            world: world,
            holding: holding
        ) ?? AutoSwitchWarning.of(
            decision: outcome.decision,
            holding: holding,
            blindness: world.blindness,
            onVacation: world.onVacation
        )

        return (outcome, warning)
    }

    func switchToB(using configuration: CLIConfiguration? = nil) throws -> Bool {
        try carryOut(ended, using: configuration)
    }

    var ended: AutoSwitchOutcome {
        let login = EndedLogin(
            hat: a.id,
            title: a.title,
            configuration: watch.liveLogin?.configuration
        )

        return AutoSwitchOutcome(
            decision: .fireAfterTheEnd(to: b.id, of: login),
            record: .afterTheEnd(of: login, to: b.id, at: now),
            notifies: true
        )
    }

    func carryOut(_ outcome: AutoSwitchOutcome, using configuration: CLIConfiguration? = nil) throws -> Bool {
        let configuration = try configuration ?? store.findConfiguration().get()

        return try store.atOnce {
            try store.hasSwitched(
                by: outcome,
                meters: .unavailable,
                targetMeters: .unavailable,
                using: configuration
            )
        }
    }

    func wearByHand(_ hat: Account) throws -> Bool {
        let configuration = try store.findConfiguration().get()

        return try store.atOnce {
            try store.hasSwitched(
                to: hat.id,
                over: nil,
                shownIn: desk.shown.configuration,
                meters: .unavailable,
                targetMeters: .unavailable,
                using: configuration
            )
        }
    }

    func token(in slot: String) -> String? {
        keychain.contents[slot].flatMap { CredentialPayload(raw: $0).accessToken }
    }

    func restart() throws {
        watch.stop()
        try store.recordCompletedChange("the hats of the test")
        settings = try JSONDecoder().decode(AppSettings.self, from: JSONEncoder().encode(settings))
        store = createStore()
        store.findRememberedLogin = { [unowned self] in settings.wornLogin }
        desk = createDesk()
        desk.syncWithTheCurrentConfiguration(reportingErrors: false)
        startTheWatch()
    }

    func source(_ name: String) throws -> String {
        try String(
            contentsOf: URL(fileURLWithPath: #filePath)
                .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
                .appendingPathComponent("Sources/Hats/\(name).swift"),
            encoding: .utf8
        )
    }
}
