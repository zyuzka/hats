import XCTest
@testable import Hats

final class PollRig {
    static let interval: TimeInterval = 300

    let wakes = NotificationCenter()
    let watch: AutoSwitchWatch
    let slots = FakeSlots([:])
    var now = Date(timeIntervalSince1970: 1_800_000_000)
    var accounts: [Account] = []
    var worn = "a"
    var answers: [String: UsageFetch] = [:]
    var asked: [String] = []
    var whenAsked: (String) -> Void = { _ in }
    var lines: [(operation: String, details: [String: String])] = []
    var whenTheNameIsReread: () -> Void = {}
    var policy = AutoSwitchPolicy(isOn: true)

    init(_ ids: [String]) {
        watch = AutoSwitchWatch(wakes: wakes)
        accounts = ids.map { id in
            var hat = Account(id: id, email: "\(id)@example.com", browser: nil)
            hat.hasStoredCredentials = true
            hat.identity = CLIIdentity(oauthAccount: [:], userID: id)

            return hat
        }
        for id in ids { store("token-\(id)", of: id) }
        policy.order = ids
        watch.silence = slots.silence
        watch.renewals = HeldRenewals()
        watch.clock = { [unowned self] in self.now }
        watch.makeWorld = { [unowned self] _ in
            var world = self.slots.world(now: self.now)
            world.now = { self.now }
            world.usage = { token in
                self.asked.append(token)
                self.whenAsked(token)
                return self.answers[token] ?? .unreachable
            }
            return world
        }
        watch.onAuthObservation = { [unowned self] refused, accepted in
            let changes = AuthObservation.changes(
                in: self.accounts,
                refused: refused,
                accepted: accepted,
                at: self.now
            )
            for change in changes {
                guard let index = self.accounts.firstIndex(where: { $0.id == change.id }) else { continue }
                self.accounts[index].authRefusedAt = change.refusedAt
            }
        }
        watch.onRenewals = { [unowned self] renewals in
            Set(self.accounts.filter { hat in
                renewals[hat.id].map { hat.allowsARenewalFor($0.account) } ?? false
            }.map(\.id))
        }
        watch.knownHats = { [unowned self] in self.accounts }
        watch.syncTheShownLogin = { [unowned self] done in
            self.whenTheNameIsReread()
            done(true)
        }
        watch.journaling = { [unowned self] in self.lines.append(($0, $1)) }
        watch.start(hats: { [unowned self] in self.hats })
    }

    deinit { watch.stop() }

    var findHats: (() -> AutoSwitchWatch.Hats)?

    var hats: AutoSwitchWatch.Hats { findHats?() ?? accounts.map { ($0.id, $0.id == worn) } }

    func slot(of id: String) -> String { id == worn ? FakeSlots.live : Slot.parked(id) }

    func store(_ token: String, of id: String, expired: Bool = false) {
        let expiry = expired ? milliseconds(now.addingTimeInterval(-60)) : nil
        slots.contents[slot(of: id)] = credential(access: token, expiresAt: expiry, refresh: "refresh-\(id)")
    }

    func putOn(_ id: String) {
        slots.contents[Slot.parked(worn)] = slots.contents[FakeSlots.live]
        slots.contents[FakeSlots.live] = slots.contents[Slot.parked(id)]
        worn = id
    }

    func poll(after wait: TimeInterval = PollRig.interval, from source: PollSource = .timer) {
        now = now.addingTimeInterval(wait)
        let landed = XCTestExpectation(description: "the poll landed")
        watch.onReadings = { _ in landed.fulfill() }
        watch.poll(hats, from: source)
        XCTAssertEqual(XCTWaiter.wait(for: [landed], timeout: 5), .completed)
    }

    func asks(for id: String) -> Int { asked.filter { $0 == "token-\(id)" }.count }

    func snapshot() -> HatsSnapshot {
        var snapshot = HatsSnapshot()
        snapshot.settings.autoSwitch = policy
        snapshot.keychain = watch.getKeychainStanding(of: accounts.map(\.id))
        snapshot.rows = accounts.map { hat in
            HatRowState(
                hat: hat,
                isWearing: hat.id == worn,
                usage: watch.readings[hat.id],
                usageTrouble: watch.troubles[hat.id],
                hasNoLimits: watch.withoutLimits.ids.contains(hat.id),
                largeLogin: watch.largeLogins.findSize(of: hat.id),
                roomSeenAt: watch.getRoomSeenAt(hat.id),
                now: now
            )
        }

        return snapshot
    }

    func outcome() -> AutoSwitchOutcome {
        let world = AutoSwitchWorld.of(snapshot: snapshot(), watch: watch, from: .aPollLanded)

        return AutoSwitchEngine.outcome(policy: policy, world: world, now: now)
    }

    func used(_ percent: Int, resets: TimeInterval = 5 * 3600) -> UsageFetch {
        let window = UsageWindow(used: percent, limit: 100, resetsAt: now.addingTimeInterval(resets))

        return .reading(UsageReading(session: window, weekly: nil))
    }
}
