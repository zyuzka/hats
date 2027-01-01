import XCTest
@testable import Hats

final class ClickOnTheWornHatTests: OffMainCase {
    private var watch: AutoSwitchWatch!
    private var puttings: [Putting] = []
    private var askedOver: [String?] = []

    override func setUpWithError() throws {
        try super.setUpWithError()
        watch = createWatch()
    }

    override func tearDown() {
        watch?.stop()
        super.tearDown()
    }

    private func wearTheLoginOfAnother(_ token: String, saidToBe answer: ProfileFetch) {
        keychain.contents[own] = login(token)
        owners.value[token] = answer
        desk.syncWithTheCurrentConfiguration(reportingErrors: false)
        poll(watch)
    }

    private func getRow(of hat: Account) throws -> HatRowState {
        let rows = ClaudeDoors.claudeRows(store.accounts, live: desk.shown.identity.email) { [watch] hat, isWearing in
            HatRowState(
                hat: hat,
                isWearing: isWearing,
                usage: watch?.readings[hat.id],
                usageTrouble: watch?.troubles[hat.id]
            )
        }

        return try XCTUnwrap(rows.first { $0.id == hat.id })
    }

    private func click(on hat: Account, confirming: Bool = false) throws -> Putting? {
        guard try getRow(of: hat).click == .wear else { return nil }
        createFlow(confirming: confirming).click(hat.id)
        let putting = try XCTUnwrap(puttings.last)
        finish(putting)

        return putting
    }

    private func createFlow(confirming: Bool) -> HandWearFlow {
        HandWearFlow(
            hat: { [unowned self] id in store.accounts.first { $0.id == id } },
            worn: { [unowned self] _ in a.id },
            shownIn: { [unowned self] in desk.shown.configuration },
            settle: { $0() },
            confirm: { _ in confirming },
            leave: { _, _, asked, go in go(asked) },
            put: { [unowned self] hat, wanted, _ in
                askedOver.append(wanted.over)
                puttings.append(putOn(hat))
            },
            redraw: {},
            journaling: { _, _ in },
            noteTheClick: { _ in },
            keepOn: { _ in }
        )
    }

    func testAClickPutsTheOwnLoginBackAndKeepsTheOtherOneInItsOwnCell() throws {
        wearTheLoginOfAnother("live-b", saidToBe: says(b))
        let row = try getRow(of: a)
        XCTAssertTrue(row.isWearing)
        XCTAssertEqual(row.usageTrouble, .wornLoginIsAnothers(b.display, isAHat: true))

        let putting = try XCTUnwrap(try click(on: a), "the click that the row asks for does nothing")

        XCTAssertTrue(try XCTUnwrap(putting.done).get())
        XCTAssertEqual(liveToken, "stored-a@b.com", "the login of the hat is in use again")
        XCTAssertEqual(token(of: b), "live-b", "the newer login of the other hat is kept in its own cell")
        XCTAssertEqual(CLIState.readIdentity(at: stateFile)?.email, a.email)

        owners.value["stored-a@b.com"] = says(a)
        poll(watch)
        XCTAssertNil(try getRow(of: a).usageTrouble)
        XCTAssertEqual(try getRow(of: a).click, .nothing, "the click is shut again")
    }

    func testAWornHatWithItsOwnLoginTakesNoClick() throws {
        owners.value["live-a"] = says(a)
        poll(watch)

        XCTAssertEqual(try getRow(of: a).click, .nothing)
        XCTAssertEqual(try getRow(of: b).click, .wear)
    }

    func testAnotherTroubleOfTheWornHatOpensNoClick() {
        for trouble in [UsageTrouble.fetchFailed("http 500"), .anothersLogin("b@b.com"), .tokenExpired] {
            let row = HatRowState(hat: a, isWearing: true, usage: nil, usageTrouble: trouble)

            XCTAssertEqual(row.click, .nothing, "\(trouble)")
        }
    }

    func testAWornHatThatNeedsASignInShowsThatInstead() throws {
        func createRow(_ hat: Account) -> HatRowState {
            HatRowState(
                hat: hat,
                isWearing: true,
                usage: nil,
                usageTrouble: .wornLoginIsAnothers("b@b.com", isAHat: true)
            )
        }
        var hat = try XCTUnwrap(store.claudeHats.first { $0.id == a.id })
        XCTAssertNil(hat.blocker())
        XCTAssertEqual(createRow(hat).click, .wear)

        hat.authRefusedAt = Date()

        XCTAssertEqual(hat.blocker(), .loginRefused)
        XCTAssertEqual(createRow(hat).click, .showBlocker)
        XCTAssertNotNil(createRow(hat).blocker)
    }

    func testAStoredLoginOfAnotherIsNotPutOnByThatClick() throws {
        wearTheLoginOfAnother("live-b", saidToBe: says(b))
        keychain.contents[Slot.parked(a.id)] = login("stored-b@b.com")
        owners.value["stored-b@b.com"] = says(b)

        let putting = try XCTUnwrap(try click(on: a))

        XCTAssertThrowsError(try XCTUnwrap(putting.done).get()) {
            guard case SwitchError.storedLoginIsAnothers = $0 else { return XCTFail("\($0)") }
        }
        XCTAssertEqual(liveToken, "live-b", "the checks of a switch by hand hold")
    }

    func testAnOwnerWithoutAHatIsNamedAndTheClickWorksAfterItIsAdded() throws {
        let address = "x@b.com"
        wearTheLoginOfAnother("live-x", saidToBe: .identity(TokenIdentity(
            email: address,
            accountUUID: "number-x",
            organizationUUID: nil,
            organizationName: nil
        )))
        let trouble = try XCTUnwrap(try getRow(of: a).usageTrouble)
        XCTAssertEqual(trouble, .wornLoginIsAnothers(address, isAHat: false))
        XCTAssertTrue(trouble.onTheRow.contains("\(address) has no hat here, so add it first, then click"))

        let early = try XCTUnwrap(try click(on: a))
        XCTAssertThrowsError(try XCTUnwrap(early.done).get()) {
            guard case SwitchError.outgoingUnknown(address) = $0 else { return XCTFail("\($0)") }
        }
        XCTAssertEqual(liveToken, "live-x", "nothing is lost by a click that comes too early")

        let added = try store.add(email: address, browser: .safari)
        let putting = try XCTUnwrap(try click(on: a))

        XCTAssertTrue(try XCTUnwrap(putting.done).get())
        XCTAssertEqual(liveToken, "stored-a@b.com")
        XCTAssertEqual(token(of: added), "live-x")
    }

    func testAHatOnVacationIsStillAskedAbout() throws {
        wearTheLoginOfAnother("live-b", saidToBe: says(b))
        try store.setVacation(a.id, on: true, at: Date())

        let putting = try XCTUnwrap(try click(on: a, confirming: true))

        XCTAssertTrue(try XCTUnwrap(putting.done).get())
        XCTAssertEqual(askedOver, [a.id], "the question of a switch by hand was asked first")
        XCTAssertEqual(liveToken, "stored-a@b.com")
    }

    func testTheWordsDoNotSayThatTheLimitsAreUsedUp() {
        let ofAHat = UsageTrouble.wornLoginIsAnothers("b@b.com", isAHat: true).onTheRow

        XCTAssertTrue(ofAHat.contains("this work counts against the limits of b@b.com"))
        XCTAssertTrue(ofAHat.hasSuffix("click this hat to put its own login back"))
        XCTAssertFalse(ofAHat.contains("spent"))
        XCTAssertFalse(ofAHat.contains("add it first"))
    }

    func testTheRowActsOnItsClickAndNothingElse() throws {
        let source = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Sources/Hats/HatRowView.swift")
        let text = try String(contentsOf: source, encoding: .utf8)
        let tapped = try XCTUnwrap(text.components(separatedBy: "private func tapped() {").last)

        XCTAssertTrue(text.contains(".onTapGesture(perform: tapped)"))
        XCTAssertTrue(tapped.contains("guard !isChanging else { return }\n        switch row.click {"))
        XCTAssertTrue(tapped.contains("case .wear: onWear()"))
        XCTAssertFalse(tapped.contains("isWearing"), "only the click of the row decides")
        XCTAssertTrue(text.contains("private var lit: Bool { hovering && row.click == .wear }"))
    }
}
