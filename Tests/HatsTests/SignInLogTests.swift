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
            \(SignInLog.header)
            visit: h…%40ex.com
            Paste code here if prompted > [code]
            Invalid code [code] for a…@ex.com
            [code]

            """)
        XCTAssertEqual(try getPermissions(), 0o600)
        XCTAssertTrue(transcript.text.contains("anna@ex.com"), "the window still shows the address")
    }

    func testACodeWithoutItsSeparatorIsHiddenWhereverItIsRepeated() throws {
        var transcript = SignInTranscript()
        transcript.sent(" Ab3dEf6hIj9kLm2n_Op ")
        transcript.read("again: Ab3dEf6hIj9kLm2n_Op\nAb3dEf6hIj9kLm2n_Op\n")

        try SignInLog(url).write(transcript)

        let text = try String(contentsOf: url, encoding: .utf8)
        XCTAssertEqual(text, "\(SignInLog.header)\n[code]\nagain: [code]\n[code]\n")
    }

    func testTheEarlierLogIsClearedOnce() throws {
        let cleared = "\(SignInLog.header)\n\(SignInLog.cleared)\n"
        for earlier in ["Invalid code. Try again.\nshort-code\n", "", SignInLog.header + " and more\n"] {
            try Data(earlier.utf8).write(to: url)
            try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: url.path)

            try SignInLog(url).clearTheEarlierLog()

            XCTAssertEqual(try String(contentsOf: url, encoding: .utf8), cleared)
            XCTAssertEqual(try getPermissions(), 0o600)
        }
    }

    func testALogOfThisVersionStays() throws {
        var transcript = SignInTranscript()
        transcript.read("Login successful.\n")
        try SignInLog(url).write(transcript)
        try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: url.path)

        try SignInLog(url).clearTheEarlierLog()

        XCTAssertEqual(try String(contentsOf: url, encoding: .utf8), "\(SignInLog.header)\nLogin successful.\n")
        XCTAssertEqual(try getPermissions(), 0o600)
    }

    func testTheLogLeavesTheFileThatALinkLeadsTo() throws {
        let files = FileManager.default
        let folder = files.temporaryDirectory.appendingPathComponent("hats-linked-\(UUID().uuidString)")
        try files.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? files.removeItem(at: folder) }
        let link = folder.appendingPathComponent("last-sign-in.log")

        for name in ["accounts.json", "operations.log"] {
            let real = folder.appendingPathComponent(name)
            try Data("contents of \(name)".utf8).write(to: real)
            try files.setAttributes([.posixPermissions: 0o644], ofItemAtPath: real.path)
            try files.createSymbolicLink(at: link, withDestinationURL: real)

            XCTAssertThrowsError(try SignInLog(link).clearTheEarlierLog()) {
                XCTAssertEqual($0 as? PrivateFileError, .leftALinkAlone("last-sign-in.log"))
            }
            XCTAssertThrowsError(try SignInLog(link).write(SignInTranscript())) {
                XCTAssertEqual($0 as? PrivateFileError, .leftALinkAlone("last-sign-in.log"))
            }

            XCTAssertEqual(try String(contentsOf: real, encoding: .utf8), "contents of \(name)")
            XCTAssertEqual(try files.attributesOfItem(atPath: real.path)[.posixPermissions] as? Int, 0o644)
            XCTAssertEqual(try files.destinationOfSymbolicLink(atPath: link.path), real.path)
            try files.removeItem(at: link)
        }
    }

    func testAMissingLogIsNotCreatedByTheClearing() throws {
        try SignInLog(url).clearTheEarlierLog()

        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
    }
}
