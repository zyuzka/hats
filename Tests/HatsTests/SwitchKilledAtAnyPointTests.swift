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
        let told: [String]
        let ownerThePollWasTold: String?
    }

    private func launchAgain(from moment: Moment) throws -> Relaunch {
        keychain.contents = moment.slots
        try moment.stateFile.write(to: stateFile)
        try moment.list.write(to: list)
        forgetTheSessions()
        store = createStore()
        desk = createDesk()
        var told: [String] = []
        desk.present = { told.append($0.localizedDescription) }
        desk.syncWithTheCurrentConfiguration(reportingErrors: true)
        let watch = createWatch()
        defer { watch.stop() }
        watch.onAuthObservation = { [unowned self] in store.noteAuthObservation(refused: $0, accepted: $1) }
        desk.attach(to: watch)
        poll(watch)
        let shown = desk.shown.identity.email
        if let hat = store.claudeHats.first(where: { $0.email == shown }) {
            if let trouble = watch.troubles[hat.id], trouble.isAboutAnothersLogin { told.append(trouble.onTheRow) }
            if hat.identityDisagreement != nil { told.append("the row says that the names disagree") }
        }

        let asked = SeenLogin(token: liveToken, isWorn: true)

        return Relaunch(
            shown: shown,
            told: told,
            ownerThePollWasTold: watch.memory.owners.getIdentity(of: asked)?.email
        )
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

        for moment in moments {
            let relaunch = try launchAgain(from: moment)

            let live = try XCTUnwrap(liveToken)
            let owner = try XCTUnwrap(hats.first { getTokens(of: $0).contains(live) })
            XCTAssertEqual(relaunch.ownerThePollWasTold, owner.email, "killed \(moment.name): Hats had the answer")
            XCTAssertTrue(
                relaunch.shown == owner.email || !relaunch.told.isEmpty,
                "killed \(moment.name): the live login is of \(owner.email), the window shows "
                    + "\(relaunch.shown ?? "nobody"), "
                    + "and the person was told nothing"
            )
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
    }
}
