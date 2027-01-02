import XCTest
@testable import Hats

final class GatewayCheckTests: XCTestCase {
    private var folder: URL!
    private var file: URL { folder.appendingPathComponent("deep/" + GatewayCheckFile.name) }

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("gateway-check-\(UUID().uuidString)")
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: folder)
        super.tearDown()
    }

    func testTheScriptIsThereForItsOwnerOnlyWhileTheGatewayServes() throws {
        XCTAssertNil(GatewayCheckFile.sync(isServing: true, keepsSessions: false, at: file))
        XCTAssertNil(GatewayCheckFile.sync(isServing: true, keepsSessions: false, at: file))

        XCTAssertEqual(try String(contentsOf: file, encoding: .utf8), GatewayCheck.ofThisLaunch.getScript(keepsSessions: false))
        let mode = try FileManager.default.attributesOfItem(atPath: file.path)[.posixPermissions] as? Int
        XCTAssertEqual(mode, 0o600)
        let names = try FileManager.default.contentsOfDirectory(atPath: file.deletingLastPathComponent().path)
        XCTAssertEqual(names, [GatewayCheckFile.name])

        XCTAssertNil(GatewayCheckFile.sync(isServing: false, keepsSessions: false, at: file))
        XCTAssertNil(GatewayCheckFile.sync(isServing: false, keepsSessions: false, at: file))
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
    }

    func testAScriptThatOthersCanReadIsWrittenAgainForItsOwnerOnly() throws {
        XCTAssertNil(GatewayCheckFile.sync(isServing: true, keepsSessions: false, at: file))
        try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: file.path)

        XCTAssertNil(GatewayCheckFile.sync(isServing: true, keepsSessions: false, at: file))

        let mode = try FileManager.default.attributesOfItem(atPath: file.path)[.posixPermissions] as? Int
        XCTAssertEqual(mode, 0o600)
    }

    func testAFolderInThePlaceOfTheScriptIsNotRemoved() throws {
        let kept = file.appendingPathComponent("kept")
        try FileManager.default.createDirectory(at: file, withIntermediateDirectories: true)
        try Data("x".utf8).write(to: kept)

        XCTAssertNil(GatewayCheckFile.sync(isServing: false, keepsSessions: false, at: file))

        XCTAssertTrue(FileManager.default.fileExists(atPath: kept.path))
    }

    func testTheScriptOfAnEarlierLaunchIsReplaced() throws {
        XCTAssertNil(GatewayCheckFile.sync(isServing: true, keepsSessions: false, at: file, check: GatewayCheck(key: "earlier")))

        XCTAssertNil(GatewayCheckFile.sync(isServing: true, keepsSessions: false, at: file))

        XCTAssertEqual(try String(contentsOf: file, encoding: .utf8), GatewayCheck.ofThisLaunch.getScript(keepsSessions: false))
    }

    func testTheAnswerDependsOnTheKeyThePortAndTheQuestion() {
        let nonce = String(repeating: "a", count: 32)
        let answer = GatewayCheck(key: "k").getAnswer(to: nonce, port: 1)

        XCTAssertEqual(answer.count, 64)
        XCTAssertNotEqual(answer, GatewayCheck(key: "l").getAnswer(to: nonce, port: 1))
        XCTAssertNotEqual(answer, GatewayCheck(key: "k").getAnswer(to: nonce, port: 2))
        XCTAssertNotEqual(answer, GatewayCheck(key: "k").getAnswer(to: String(nonce.reversed()) + "b", port: 1))
    }

    func testOnlyThirtyTwoHexadecimalDigitsAreAQuestion() {
        let good = "0123456789abcdef0123456789abcdef"
        XCTAssertEqual(GatewayCheck.findNonce(in: GatewayPaths.probe + good), good)
        for bad in ["", "0", good + "0", good.uppercased(), good + "\n", String(repeating: "\u{FF11}", count: 32)] {
            XCTAssertNil(GatewayCheck.findNonce(in: GatewayPaths.probe + bad), bad)
        }
        XCTAssertNil(GatewayCheck.findNonce(in: "/" + good))
    }

    func testThePathInTheProfileIsTheSameOnEveryMacAndSafeInAShell() {
        XCTAssertEqual(
            GatewayCheckFile.getShellPath(
                of: "/Users/a/Library/Application Support/Hats/gateway-check.sh",
                home: "/Users/a"
            ),
            "~/Library/Application\\ Support/Hats/gateway-check.sh"
        )
        XCTAssertEqual(GatewayCheckFile.getShellPath(of: "/tmp/$(id);x", home: "/Users/a"), "/tmp/\\$\\(id\\)\\;x")
    }

    func testABlockOfTheTimeOfThePublicMarkerIsReplaced() {
        let url = "http://127.0.0.1:8787"
        let block = ShellEnvironment.block(baseURL: url, dialect: .posix)
        let check = "/bin/sh \(GatewayCheckFile.getShellPath()) \(url) 2>/dev/null"
        let old = block.replacingOccurrences(
            of: check,
            with: "/usr/bin/curl -sf --noproxy '*' -m 1 \(url)/__gateway__/status | /usr/bin/grep -qF -- hats-gateway"
        )

        let updated = ShellEnvironment.applied(to: "x=1\n" + old + "\n", baseURL: url, dialect: .posix, serving: true)

        XCTAssertNotEqual(old, block)
        XCTAssertEqual(updated, "x=1\n" + block + "\n")
    }

    func testTheScriptOfAnotherRunningCopyIsLeftAlone() throws {
        let other = GatewayCheck(key: "other")
        XCTAssertNil(GatewayCheckFile.sync(isServing: true, keepsSessions: false, at: file, check: other))

        XCTAssertNil(GatewayCheckFile.sync(isServing: false, keepsSessions: false, at: file))

        XCTAssertEqual(try String(contentsOf: file, encoding: .utf8), other.getScript(keepsSessions: false))
    }

    func testAScriptThatCannotBeWrittenIsTold() throws {
        try Data().write(to: folder)

        XCTAssertNotNil(GatewayCheckFile.sync(isServing: true, keepsSessions: false, at: file))
    }

    func testAChangeOfTheSwitchReachesTheScriptAndTheScriptIsStillOurs() throws {
        XCTAssertNil(GatewayCheckFile.sync(isServing: true, keepsSessions: false, at: file))
        XCTAssertNil(GatewayCheckFile.sync(isServing: true, keepsSessions: true, at: file))
        XCTAssertEqual(
            try String(contentsOf: file, encoding: .utf8),
            GatewayCheck.ofThisLaunch.getScript(keepsSessions: true)
        )

        XCTAssertNil(GatewayCheckFile.sync(isServing: false, keepsSessions: false, at: file))

        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
    }

    func testAScriptThatCannotBeRewrittenDoesNotKeepAnEarlierConsent() throws {
        let place = file.deletingLastPathComponent()
        XCTAssertNil(GatewayCheckFile.sync(isServing: true, keepsSessions: true, at: file))
        let long = place.appendingPathComponent(String(repeating: "n", count: 230))
        try FileManager.default.moveItem(at: file, to: long)

        let trouble = GatewayCheckFile.sync(isServing: true, keepsSessions: false, at: long)

        XCTAssertNotNil(trouble, "the temporary name is longer than a file name may be")
        XCTAssertFalse(FileManager.default.fileExists(atPath: long.path))
    }
}
