import XCTest
@testable import Hats

final class SignInLogTests: XCTestCase {
    private let code = "Ab3dEf6hIj9kLm2n_Op#Qr5sTu8vWx1yZa4b-Cd"
    private var url = URL(fileURLWithPath: "/")

    override func setUp() {
        url = FileManager.default.temporaryDirectory.appendingPathComponent("hats-sign-in-\(UUID().uuidString).log")
    }

    override func tearDown() { try? FileManager.default.removeItem(at: url) }

    private func getPermissions() throws -> Int? {
        try FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions] as? Int
    }

    func testNeitherTheCodeNorTheAddressIsWritten() throws {
        var transcript = SignInTranscript()
        transcript.read("visit: https://x.com/a?login_hint=anna%40ex.com\n\(SignInTranscript.prompt) if prompted > ")
        transcript.sent(code)
        transcript.read("Invalid code Ab3dEf6hIj9kLm2n_Op for anna@ex.com\n")
        transcript.sent("a-code")

        try SignInLog(url).write(transcript)

        XCTAssertEqual(try String(contentsOf: url, encoding: .utf8), """
            visit: https://x.com/a?login_hint=a…%40ex.com
            Paste code here if prompted > [code]
            Invalid code [code] for a…@ex.com
            [code]

            """)
        XCTAssertEqual(try getPermissions(), 0o600)
        XCTAssertTrue(transcript.text.contains("anna@ex.com"), "the window still shows the address")
    }

    func testTheEarlierLogLosesItsCodeAndItsAddress() throws {
        for earlier in [code, String(code.prefix(19)) + "xyz"] {
            try Data("anna@ex.com\nPaste code here if prompted > \(earlier)\nLogin successful.\n".utf8).write(to: url)

            try SignInLog(url).hideWhatWasWritten()

            XCTAssertEqual(
                try String(contentsOf: url, encoding: .utf8),
                "a…@ex.com\nPaste code here if prompted > [code]\nLogin successful.\n"
            )
            XCTAssertEqual(try getPermissions(), 0o600)
        }
    }

    func testACodeOnALineOfItsOwnIsHiddenInTheEarlierLog() throws {
        try Data("Invalid code. Try again.\n\(code)\n".utf8).write(to: url)

        try SignInLog(url).hideWhatWasWritten()

        XCTAssertEqual(try String(contentsOf: url, encoding: .utf8), "Invalid code. Try again.\n[code]\n")
    }

    func testAnEarlierLogWithNothingToHideIsClosedToOthers() throws {
        try Data("closed\n".utf8).write(to: url)
        try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: url.path)

        try SignInLog(url).hideWhatWasWritten()

        XCTAssertEqual(try String(contentsOf: url, encoding: .utf8), "closed\n")
        XCTAssertEqual(try getPermissions(), 0o600)
    }

    func testAnAnswerOnTheLineOfThePromptStays() {
        let text = "Paste code here if prompted > Login successful."

        XCTAssertEqual(SignInLog.getHidden(text, codes: []), text)
    }

    func testAMissingLogIsNotCreatedByTheHiding() throws {
        try SignInLog(url).hideWhatWasWritten()

        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
    }
}
