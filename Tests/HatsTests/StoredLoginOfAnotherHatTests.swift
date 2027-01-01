import XCTest
@testable import Hats

final class StoredLoginOfAnotherHatTests: OffMainCase {
    func testAStoredLoginOfAnotherHatIsNotPutOnInPlaceOfARenewedOne() throws {
        let ofB = try XCTUnwrap(keychain.contents[Slot.parked(b.id)])
        keychain.contents[Slot.parked(a.id)] = ofB
        owners.value = ["live-a": says(a), "stored-\(b.email)": says(b)]
        let live = try XCTUnwrap(keychain.contents[own])
        store.noteExchanged([a.id: [try XCTUnwrap(CredentialPayload(raw: live).renewalMark)]])

        let putting = putOn(a)
        finish(putting)

        XCTAssertEqual(liveToken, "live-a", "the login of B is live under the name of A")
        XCTAssertThrowsError(
            try XCTUnwrap(putting.done).get(),
            "the switch says that it went well"
        ) {
            guard case SwitchError.storedLoginIsAnothers(let hat, let owner) = $0 else { return XCTFail("\($0)") }
            XCTAssertEqual([hat, owner], [a.display, b.display])
        }
        XCTAssertEqual(keychain.contents[Slot.parked(b.id)], ofB)
        XCTAssertEqual(CLIState.readIdentity(at: stateFile)?.email, a.email)
    }

    func testAStoredLoginOfItsOwnIsPutOnWithoutAQuestionAboutIt() throws {
        owners.value = ["live-a": says(a)]
        let live = try XCTUnwrap(keychain.contents[own])
        store.noteExchanged([a.id: [try XCTUnwrap(CredentialPayload(raw: live).renewalMark)]])
        var askedBefore: [String]?
        keychain.whenWritten = { [unowned self] in if $0 == own { askedBefore = profilesAsked.value } }

        let putting = putOn(a)
        finish(putting)

        XCTAssertTrue(try XCTUnwrap(putting.done).get())
        XCTAssertEqual(liveToken, "stored-\(a.email)")
        XCTAssertEqual(askedBefore, ["live-a"], "only the live login was asked about before the change")
    }
}
