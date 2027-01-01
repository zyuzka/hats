import XCTest
@testable import Hats

final class SwitchThatCannotGoBackTests: OffMainCase {
    private struct NameNotWritten: Error {}

    private struct SwitchWentThrough: Error {}

    private var liveWrites: [String?] {
        keychain.writes.filter { $0.service == own }.map { CredentialPayload(raw: $0.data).accessToken }
    }

    private func putOnBAndFail() throws -> Error {
        let putting = putOn(b)
        finish(putting)
        guard case .failure(let error) = try XCTUnwrap(putting.done) else {
            throw SwitchWentThrough()
        }

        return error
    }

    private func assertTheNextSwitchSortsTheLogins(line: UInt = #line) throws {
        let putting = putOn(c)
        finish(putting)
        XCTAssertTrue(try XCTUnwrap(putting.done).get(), line: line)
        XCTAssertEqual(token(of: a), "live-a", "the slot of A", line: line)
        XCTAssertEqual(token(of: b), "stored-\(b.email)", "the slot of B", line: line)
        XCTAssertEqual(liveToken, "stored-c", "the live login", line: line)
        XCTAssertEqual(CLIState.readIdentity(at: stateFile)?.email, c.email, line: line)
        XCTAssertEqual(store.activeID, c.id, line: line)
    }

    func testAFailedWayBackIsNamedAndTheNextSwitchPutsEveryLoginInItsPlace() throws {
        let writing = store.writingIdentity
        store.writingIdentity = { _, _ in throw NameNotWritten() }
        keychain.whenWritten = { [unowned self] in if $0 == own { keychain.writeFailures = [own] } }

        let error = try putOnBAndFail()

        guard case SwitchError.rollbackFailed(let hat, _, _) = error else {
            return XCTFail("the person is not told that the earlier login did not come back: \(error)")
        }
        XCTAssertEqual(hat, b.display)
        XCTAssertEqual(liveWrites, ["stored-\(b.email)", "live-a"], "the earlier login was tried")
        XCTAssertEqual(store.activeID, a.id)
        XCTAssertEqual(token(of: a), "live-a", "the login of A is not lost")
        XCTAssertEqual(CLIState.readIdentity(at: stateFile)?.email, a.email)

        keychain.whenWritten = { _ in }
        keychain.writeFailures = []
        store.writingIdentity = writing
        try assertTheNextSwitchSortsTheLogins()
    }

    func testALiveLoginThatCannotBeReadOnTheWayBackIsNotOverwritten() throws {
        keychain.whenWritten = { [unowned self] in if $0 == own { keychain.readFailures = [own] } }

        let error = try putOnBAndFail()

        guard case SwitchError.liveSlotUnreadableDuringRollback(let hat, _) = error else {
            return XCTFail("the person is not told that the live login could not be read: \(error)")
        }
        XCTAssertEqual(hat, b.display)
        XCTAssertEqual(liveWrites, ["stored-\(b.email)"], "nothing is written over a login nobody could read")
        XCTAssertEqual(store.activeID, a.id)
        XCTAssertEqual(token(of: a), "live-a", "the login of A is not lost")
        XCTAssertEqual(CLIState.readIdentity(at: stateFile)?.email, a.email)

        keychain.whenWritten = { _ in }
        keychain.readFailures = []
        try assertTheNextSwitchSortsTheLogins()
    }
}
