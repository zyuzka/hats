import XCTest
@testable import Hats

final class ClaudeRefreshLockTests: XCTestCase {
    private var home = URL(fileURLWithPath: "/")

    override func setUpWithError() throws {
        home = FileManager.default.temporaryDirectory.appendingPathComponent("hats-lock-\(UUID().uuidString.prefix(8))")
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if home.path != "/" { try? FileManager.default.removeItem(at: home) }
    }

    private func createLock(_ variables: [String: String] = [:]) -> ClaudeRefreshLock {
        ClaudeRefreshLock(of: CLIConfiguration(variables: variables, source: .ourOwn, home: home.path))
    }

    private func setHeld(touched: Date = Date()) throws -> ClaudeRefreshLock {
        let lock = createLock()
        let folder = try XCTUnwrap(lock.folder)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try FileManager.default.setAttributes([.modificationDate: touched], ofItemAtPath: folder.path)

        return lock
    }

    func testTheLockIsInTheFolderOfTheItemThatHatsWrites() {
        let (secure, config) = (CLIState.secureStorageDirVariable, CLIState.configDirVariable)
        let usual = home.path + "/.claude"
        for (variables, folder) in [
            ([:], usual),
            ([config: "/x"], "/x"),
            ([secure: "/y"], "/y"),
            ([secure: "/y", config: "/x"], "/y"),
            ([secure: "", config: "/x"], usual),
            ([config: "relative"], usual),
        ] as [([String: String], String)] {
            XCTAssertEqual(createLock(variables).folder?.path, folder + "/.oauth_refresh.lock", "\(variables)")
        }
    }

    func testAFolderWithoutAnAbsolutePathIsUnreadable() {
        guard case .unreadable = createLock([CLIState.secureStorageDirVariable: "relative"]).getState() else {
            return XCTFail("Hats does not know from where Claude Code counts the path")
        }
    }

    func testTheAgeOfTheMarkTellsALiveLockFromAnAbandonedOne() throws {
        XCTAssertEqual(createLock().getState(), .free, "no lock")
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        for (age, state) in [
            (0, .held),
            (-1, .held),
            (59, .held),
            (60, .held),
            (61, .free),
        ] as [(TimeInterval, ClaudeRefreshLock.State)] {
            let lock = try setHeld(touched: now.addingTimeInterval(-age))
            XCTAssertEqual(lock.getState(at: now), state, "\(age) seconds")
        }
    }

    func testAFileInPlaceOfTheFolderAndAClosedFolderAreUnreadable() throws {
        let folder = try XCTUnwrap(createLock().folder)
        let parent = folder.deletingLastPathComponent().path
        try FileManager.default.createDirectory(atPath: parent, withIntermediateDirectories: true)
        try Data().write(to: folder)
        XCTAssertEqual(createLock().getState(), .unreadable("it is not a folder"))

        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: parent)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: parent) }
        XCTAssertEqual(createLock().getState(), .unreadable("Permission denied"))
    }

    func testTheWaitEndsWithTheLockOrAtTheLimit() throws {
        let lock = try setHeld()
        let late = lock.waitForTheEnd(within: 0.3)
        XCTAssertFalse(late.hasEnded)
        XCTAssertGreaterThanOrEqual(late.seconds, 0.3)
        XCTAssertLessThan(late.seconds, 2)

        let folder = try XCTUnwrap(lock.folder)
        DispatchQueue.global().asyncAfter(deadline: .now() + 0.3) { try? FileManager.default.removeItem(at: folder) }
        let ended = lock.waitForTheEnd(within: 10)
        XCTAssertTrue(ended.hasEnded)
        XCTAssertLessThan(ended.seconds, 9)
    }

    func testAllWaitsOfOneChangeShareTheLimit() {
        let operation = LoginOperation(among: []) { return }
        XCTAssertEqual(operation.findTimeToWait(within: 10), 10)
        operation.take(.renewal(RenewalWait(hasEnded: true, seconds: 4)))
        XCTAssertEqual(operation.findTimeToWait(within: 10), 6)
        operation.take(.renewal(RenewalWait(hasEnded: false, seconds: 6)))
        XCTAssertNil(operation.findTimeToWait(within: 10))
    }

    func testALockThatComesAgainAndAgainDoesNotKeepTheChangeForever() {
        let operation = LoginOperation(among: []) { return }
        for _ in 1...LoginOperation.mostRenewalWaits {
            XCTAssertNotNil(operation.findTimeToWait(within: 10))
            operation.take(.renewal(RenewalWait(hasEnded: true, seconds: 0)))
        }
        XCTAssertNil(operation.findTimeToWait(within: 10))
    }

    func testAWaitTakesNoQuestionAndItsEndGivesThemAllBack() {
        let operation = LoginOperation(among: []) { return }
        let configuration = CLIConfiguration(variables: [:], source: .ourOwn, home: home.path)
        for _ in 1...LoginOperation.mostQuestions { XCTAssertTrue(operation.canAsk(.sessionSlots)) }
        XCTAssertTrue(operation.canAsk(.renewal(configuration, within: 1)))
        XCTAssertFalse(operation.canAsk(.sessionSlots))

        operation.take(.renewal(RenewalWait(hasEnded: true, seconds: 0)))
        for _ in 1...LoginOperation.mostQuestions { XCTAssertTrue(operation.canAsk(.sessionSlots)) }
    }
}
