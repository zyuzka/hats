import XCTest
@testable import Hats

final class SwitchKilledAtAnyPointTests: OffMainCase {
    private struct Moment {
        let name: String
        let slots: [String: Data]
        let stateFile: Data
        let list: Data
    }

    private var list: URL { home.appendingPathComponent("accounts.json") }

    private func take(_ name: String) -> Moment {
        Moment(
            name: name,
            slots: keychain.contents,
            stateFile: (try? Data(contentsOf: stateFile)) ?? Data(),
            list: (try? Data(contentsOf: list)) ?? Data()
        )
    }

    private func getTokens(of hat: Account) -> [String] {
        hat.id == a.id ? ["live-a", "stored-\(a.email)"] : hat.id == b.id ? ["stored-\(b.email)"] : ["stored-c"]
    }

    private func getMomentsOfASwitchToB() throws -> [Moment] {
        let places = [own: "the live login", Slot.parked(a.id): "the slot of A"]
        var moments = [take("before the first write")]
        keychain.whenWritten = { [unowned self] in moments.append(take("after the write of \(places[$0] ?? $0)")) }
        let writing = store.writingIdentity
        store.writingIdentity = { [unowned self] in
            try writing($0, $1)
            moments.append(take("after the write of the name"))
        }
        let putting = putOn(b)
        finish(putting)
        XCTAssertTrue(try XCTUnwrap(putting.done).get())
        keychain.whenWritten = { _ in }
        moments.append(take("after the write of the list"))

        return moments
    }

    private struct Relaunch {
        let shown: String?
        let row: HatRowState?
        let presented: [String]
        let ownerThePollWasTold: String?
    }

    private func launchAgain(from moment: Moment) throws -> Relaunch {
        keychain.contents = moment.slots
        try moment.stateFile.write(to: stateFile)
        try moment.list.write(to: list)
        forgetTheSessions()
        store = createStore()
        desk = createDesk()
        var presented: [String] = []
        desk.present = { presented.append($0.localizedDescription) }
        desk.syncWithTheCurrentConfiguration(reportingErrors: true)
        let watch = createWatch()
        defer { watch.stop() }
        watch.onAuthObservation = { [unowned self] in store.noteAuthObservation(refused: $0, accepted: $1) }
        desk.attach(to: watch)
        poll(watch)
        let shown = desk.shown.identity.email
        let rows = ClaudeDoors.claudeRows(store.accounts, live: shown) { hat, isWearing in
            HatRowState(
                hat: hat,
                isWearing: isWearing,
                usage: watch.readings[hat.id],
                usageTrouble: watch.troubles[hat.id]
            )
        }
        let asked = SeenLogin(token: liveToken, isWorn: true)

        return Relaunch(
            shown: shown,
            row: rows.first(where: \.isWearing),
            presented: presented,
            ownerThePollWasTold: watch.memory.owners.getIdentity(of: asked)?.email
        )
    }

    private func getTexts(_ row: HatRowState, _ display: UsageDisplay) -> [String] {
        RowDetail.lines(of: row, display: display, handover: nil).compactMap {
            guard case .text(let text, _) = $0 else { return nil }

            return text
        }
    }

    private func assertTheRow(_ relaunch: Relaunch, tellsAbout owner: Account, _ name: String) throws {
        let row = try XCTUnwrap(relaunch.row, "killed \(name): no row is worn")
        let isItsOwn = relaunch.shown == owner.email
        let line = UsageTrouble.wornLoginIsAnothers(owner.display, isAHat: true).onTheRow
        XCTAssertEqual(row.address, relaunch.shown, "killed \(name)")
        XCTAssertEqual(row.click, isItsOwn ? .nothing : .wear, "killed \(name)")
        for display in UsageDisplay.allCases {
            XCTAssertEqual(getTexts(row, display).contains(line), !isItsOwn, "killed \(name): \(display)")
        }
    }

    func testAfterAKillAtAnyPointTheShownHatOwnsTheLiveLoginOrThePersonIsTold() throws {
        let hats: [Account] = [a, b, c]
        owners.value = hats.reduce(into: [:]) { answers, hat in
            for token in getTokens(of: hat) { answers[token] = says(hat) }
        }
        let moments = try getMomentsOfASwitchToB()
        XCTAssertEqual(moments.map(\.name), [
            "before the first write",
            "after the write of the slot of A",
            "after the write of the live login",
            "after the write of the name",
            "after the write of the list",
        ])

        var torn: [String] = []
        for moment in moments {
            let relaunch = try launchAgain(from: moment)

            let live = try XCTUnwrap(liveToken)
            let owner = try XCTUnwrap(hats.first { getTokens(of: $0).contains(live) })
            XCTAssertEqual(relaunch.ownerThePollWasTold, owner.email, "killed \(moment.name): Hats had the answer")
            XCTAssertEqual(relaunch.presented, [], "killed \(moment.name)")
            try assertTheRow(relaunch, tellsAbout: owner, moment.name)
            if relaunch.shown != owner.email { torn.append(moment.name) }
            for hat in hats {
                let stored = try XCTUnwrap(token(of: hat), "killed \(moment.name): \(hat.email) has no login")
                XCTAssertTrue(
                    getTokens(of: hat).contains(stored),
                    "killed \(moment.name): the slot of \(hat.email) holds \(stored)"
                )
            }
            XCTAssertTrue(
                [live, token(of: a)].contains("live-a"),
                "killed \(moment.name): the newest login of A is lost"
            )
        }
        XCTAssertEqual(torn, ["after the write of the live login"])
    }
}
