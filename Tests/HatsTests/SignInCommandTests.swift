import XCTest
@testable import Hats

final class SignInCommandTests: XCTestCase {
    func testTheAccountBeingSignedInIsPassedAsTheEmailHint() throws {
        let command = try SignInCommand.of(
            executable: "/bin/claude",
            email: "a@b.com",
            browser: nil,
            environment: [:]
        )

        XCTAssertEqual(command.executable, "/bin/claude")
        XCTAssertEqual(command.arguments, ["auth", "login", "--email", "a@b.com"])
    }

    func testNoAddressMeansNoHintRatherThanAnEmptyOne() throws {
        let command = try SignInCommand.of(
            executable: "/bin/claude",
            email: "",
            browser: nil,
            environment: [:]
        )

        XCTAssertEqual(command.arguments, ["auth", "login"],
                       "an empty --email would pre-populate the login page with nothing and read "
                           + "as a defect on screen")
    }

    func testTheBrowserWrapperReachesTheCommandAsAPathRatherThanAShellWord() throws {
        let command = try SignInCommand.of(
            executable: "/bin/claude",
            email: "a@b.com",
            browser: .chromeProfile("Profile 1"),
            environment: [:]
        )
        let browser = try XCTUnwrap(command.environment["BROWSER"])

        XCTAssertFalse(browser.hasPrefix("'"),
                       "the shell used to split that assignment; a Process does not, so a quoted "
                           + "path would be handed to the CLI with the quotes in it")
        XCTAssertTrue(FileManager.default.isExecutableFile(atPath: browser))
    }

    func testTheCommandInheritsTheEnvironmentItRunsIn() throws {
        let own = ["HOME": "/home-of-hats"]
        let command = try SignInCommand.of(
            executable: "/bin/claude",
            email: nil,
            browser: nil,
            environment: own
        )

        XCTAssertEqual(command.environment["HOME"], "/home-of-hats")
        XCTAssertNil(command.environment["BROWSER"],
                     "no browser chosen means the CLI keeps whatever the system does, and an "
                         + "invented value would send the login to the wrong profile")
    }

    func testTheFolderOfTheCopyComesFirstOnThePath() throws {
        let command = try SignInCommand.of(
            executable: "/some/bin/claude",
            email: nil,
            browser: nil,
            environment: [:]
        )

        XCTAssertEqual(command.environment["PATH"]?.split(separator: ":").first, "/some/bin",
                       "an npm copy is a node script, and the node it needs sits beside it")
    }

    func testMovedToAnotherCopyItKeepsEverythingButTheCopyAndItsFolder() {
        let command = SignInCommand(
            executable: "/a/claude",
            arguments: ["auth", "login", "--email", "a@b.com"],
            environment: ["PATH": "/a:/usr/bin", "BROWSER": "/wrapper.sh"]
        )

        XCTAssertEqual(command.createCopy(startedFrom: "/b/claude", own: ["PATH": "/usr/bin"]), SignInCommand(
            executable: "/b/claude",
            arguments: ["auth", "login", "--email", "a@b.com"],
            environment: ["PATH": "/b:/usr/bin", "BROWSER": "/wrapper.sh"]
        ))
    }
}
