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

    private func createLogin(_ token: String, account: String, organization: String) throws -> Data {
        try JSONSerialization.data(withJSONObject: ["claudeAiOauth": [
            "accessToken": token,
            "refreshToken": "r-\(token)",
            "expiresAt": 2_000_000_000_000,
            "accountUuid": account,
            "organizationUuid": organization,
        ] as [String: Any]])
    }

    private func putOnB(holding account: String, saidToBe answer: ProfileFetch?) throws -> Result<Bool, Error> {
        keychain.contents[Slot.parked(b.id)] = try createLogin("old", account: account, organization: "o1")
        owners.value = ["live-a": says(a)]
        owners.mutate { $0["old"] = answer }
        let putting = putOn(b)
        finish(putting)

        return try XCTUnwrap(putting.done)
    }

    func testAnOlderLoginOfAnotherHatIsNotPutOnThoughNoSlotHoldsTheSameOne() throws {
        for answer in [says(a), nil] {
            let before = keychain.contents.filter { $0.key != Slot.parked(b.id) }

            let result = try putOnB(holding: "number-\(a.email)", saidToBe: answer)

            XCTAssertThrowsError(try result.get(), "answered: \(answer != nil)") {
                guard case SwitchError.storedLoginIsAnothers(let hat, let owner) = $0 else { return XCTFail("\($0)") }
                XCTAssertEqual([hat, owner], [b.display, a.display])
            }
            XCTAssertEqual(keychain.contents.filter { $0.key != Slot.parked(b.id) }, before)
            XCTAssertEqual(keychain.writes.count, 0, "answered: \(answer != nil)")
            XCTAssertEqual(CLIState.readIdentity(at: stateFile)?.email, a.email)
        }
    }

    func testTheWordOfTheServerGoesBeforeTheAccountInsideTheLogin() throws {
        XCTAssertTrue(try putOnB(holding: "number-\(a.email)", saidToBe: says(b)).get())
        XCTAssertEqual(liveToken, "old")
    }

    func testAnotherOrganizationOfTheSameAccountDoesNotStopTheSwitch() throws {
        let answer = ProfileFetch.identity(TokenIdentity(
            email: b.email,
            accountUUID: "number-\(b.email)",
            organizationUUID: "o2",
            organizationName: nil
        ))

        for isHeldTwice in [false, true] {
            if isHeldTwice {
                keychain.contents[Slot.parked(c.id)] = try createLogin(
                    "old",
                    account: "number-\(b.email)",
                    organization: "o1"
                )
                try setLive(a, token: "live-a")
            }
            profilesAsked.value = []
            keychain.whenWritten = { [unowned self] in
                if $0 == own { XCTAssertEqual(profilesAsked.value.contains("old"), isHeldTwice) }
            }

            XCTAssertTrue(
                try putOnB(holding: "number-\(b.email)", saidToBe: answer).get(),
                "the server was asked: \(isHeldTwice)"
            )
            XCTAssertEqual(liveToken, "old")
        }
    }
}
