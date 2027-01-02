@testable import Hats
import XCTest

final class LoginFileTests: WornLoginCase {
    private var folder: URL { home.appendingPathComponent(".claude") }
    private var file: URL { folder.appendingPathComponent(".credentials.json") }

    private func setFile(_ data: Data) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try data.write(to: file)
    }

    private func putOnB(byHand isByHand: Bool) throws -> Bool { isByHand ? try wearByHand(b) : try switchToB() }

    func testALoginThatOnlyTheFileHoldsStopsTheSwitch() throws {
        for isByHand in [false, true] {
            try wearA(endsIn: 3600)
            keychain.contents[own] = nil
            openTheMenu()
            let kept = try login("in-the-file", endsIn: 3600)
            try setFile(kept)
            keychain.writes = []

            XCTAssertThrowsError(try putOnB(byHand: isByHand)) {
                guard case SwitchError.liveLoginIsInAFile(file.path) = $0 else { return XCTFail("\($0)") }
                XCTAssertTrue($0.localizedDescription.contains(file.path))
                XCTAssertFalse($0.localizedDescription.contains("in-the-file"))
            }
            XCTAssertEqual(keychain.writes.map(\.service), [])
            XCTAssertNil(keychain.contents[own])
            XCTAssertEqual(try Data(contentsOf: file), kept)

            try FileManager.default.removeItem(at: file)
            XCTAssertTrue(try putOnB(byHand: isByHand))
            XCTAssertEqual(token(in: own), "stored-b@b.com")
        }
    }

    func testTheFileIsNamedAlsoWhenTheHatInUseWasExpected() throws {
        try wearA(endsIn: 3600)
        keychain.contents[own] = nil
        openTheMenu()
        try setFile(try login("in-the-file", endsIn: nil))
        let configuration = try store.findConfiguration().get()

        XCTAssertThrowsError(try store.atOnce {
            try store.hasSwitched(
                to: b.id,
                over: a.email,
                meters: .unavailable,
                targetMeters: .unavailable,
                using: configuration
            )
        }) {
            guard case SwitchError.liveLoginIsInAFile = $0 else { return XCTFail("\($0)") }
        }
        XCTAssertNil(keychain.contents[own])
    }

    func testALoginThatMovesToTheFileBeforeTheWriteStopsTheSwitch() throws {
        func prepare() throws {
            try wearA(endsIn: 3600)
            keychain.contents[own] = nil
            openTheMenu()
            keychain.writes = []
        }
        try prepare()
        var last = 0
        keychain.whenRead = { [unowned self] in if $0 == own, keychain.writes.isEmpty { last += 1 } }
        XCTAssertTrue(try wearByHand(b))
        keychain.whenRead = { _ in }

        try prepare()
        let kept = try login("in-the-file", endsIn: 3600)
        var reads = 0
        keychain.whenRead = { [unowned self] in
            if $0 == own { reads += 1 }
            if $0 == own, reads == last { try? setFile(kept) }
        }
        XCTAssertThrowsError(try wearByHand(b)) {
            guard case SwitchError.liveLoginIsInAFile = $0 else { return XCTFail("\($0)") }
        }
        XCTAssertEqual(reads, last, "the file came with the last read")
        XCTAssertEqual(keychain.writes.map(\.service), [])
        XCTAssertEqual(store.activeID, a.id)
    }

    func testAFileThatIsNotPlainIsNotWaitedFor() throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        XCTAssertEqual(mkfifo(file.path, 0o600), 0)
        try wearA(endsIn: 3600)
        keychain.contents[own] = nil
        openTheMenu()

        XCTAssertTrue(try wearByHand(b))
    }

    func testAFileWithoutALoginDoesNotStopTheSwitch() throws {
        for data in [Data(), Data("{".utf8), Data("{}".utf8), try emptied(services: ["server"]), try login("ended", endsIn: -60)] {
            try wearA(endsIn: 3600)
            keychain.contents[own] = nil
            openTheMenu()
            try setFile(data)

            XCTAssertTrue(try wearByHand(b), String(bytes: data, encoding: .utf8) ?? "")
            XCTAssertEqual(try Data(contentsOf: file), data)
        }
    }

    func testAnOldFileBesideALoginInTheKeychainDoesNotStopTheSwitch() throws {
        try wearA(endsIn: 3600)
        try setFile(try login("in-the-file", endsIn: 3600))

        XCTAssertTrue(try wearByHand(b))
        XCTAssertEqual(token(in: Slot.parked(a.id)), "live-a")
    }

    func testTheFileIsInTheFolderOfTheLogin() {
        let folders = [
            ([:], "/home/.claude"),
            ([CLIState.configDirVariable: "/x"], "/x"),
            ([CLIState.configDirVariable: "/x", CLIState.secureStorageDirVariable: "/y"], "/y"),
        ]
        for (variables, folder) in folders {
            let configuration = CLIConfiguration(variables: variables, source: .liveCLI, home: "/home")
            XCTAssertEqual(LoginFile(of: configuration).url?.path, folder + "/.credentials.json")
        }
    }
}
