import XCTest
@testable import Hats

final class ClaudeCopiesTests: XCTestCase {
    private var files: ClaudeCopyFiles!

    override func setUpWithError() throws { files = try ClaudeCopyFiles() }

    override func tearDown() { files.removeAll() }

    private func getRefusal(_ copies: ClaudeCopies) -> SwitchError? {
        do {
            let copy = try copies.findForSignIn()
            XCTFail("chose \(copy.path)")
            return nil
        } catch {
            return error as? SwitchError
        }
    }

    func testOfTwoWorkingCopiesTheNewestIsTaken() throws {
        try files.add("homebrew", ClaudeCopyFiles.working("2.1.99"))
        let newest = try files.add("local", ClaudeCopyFiles.working("2.1.354"))

        XCTAssertEqual(try files.createCopies().findForSignIn().path, newest)
    }

    func testOfTwoCopiesOfOneVersionTheFirstOfTheListIsTaken() throws {
        let first = try files.add("homebrew", ClaudeCopyFiles.working("2.1.354"))
        try files.add("local", ClaudeCopyFiles.working("2.1.354"))

        XCTAssertEqual(try files.createCopies().findForSignIn().path, first)
    }

    func testAStubIsSkippedAndTheWornHatIsKnown() throws {
        let stub = try files.add("homebrew", ClaudeCopyFiles.stub)
        let working = try files.add("local", ClaudeCopyFiles.working("2.1.354"))
        let copies = files.createCopies()

        XCTAssertEqual(CLI.findStatus(from: copies)?.email, "a@b.com")
        XCTAssertEqual(try copies.findForSignIn().path, working)
        XCTAssertEqual(try copies.findForSignIn().path, working)

        XCTAssertEqual(files.getLines("claudeCopy.skipped"), [[
            "path": stub,
            "reason": "it could not start: Exec format error",
        ]], "one line, though three searches met the stub")
        XCTAssertEqual(files.getLines("claudeCopy.chosen"), [[
            "path": working,
            "reason": "no copy was chosen before",
            "version": "2.1.354",
        ]])
    }

    func testAScriptWithoutItsInterpreterIsSkipped() throws {
        let script = try files.add("homebrew", ClaudeCopyFiles.withoutInterpreter)
        let working = try files.add("local", ClaudeCopyFiles.working("2.1.354"))

        XCTAssertEqual(try files.createCopies().findForSignIn().path, working)
        let line = try XCTUnwrap(files.getLines("claudeCopy.skipped").first)
        XCTAssertEqual(line["path"], script)
        XCTAssertTrue(line["reason"]?.hasPrefix("exit code 127") == true, "\(line)")
    }

    func testACopyThatHangsIsSkippedAtTheLimit() throws {
        let hung = try files.add("homebrew", "#!/bin/sh\nexec sleep 60\n")
        let working = try files.add("local", ClaudeCopyFiles.working("2.1.354"))

        XCTAssertEqual(try files.createCopies(ClaudeCopyLimits(version: 2)).findForSignIn().path, working)
        XCTAssertEqual(files.getLines("claudeCopy.skipped"), [["path": hung, "reason": "timed out"]])
    }

    func testACopyThatSaysNoVersionIsSkipped() throws {
        try files.add("homebrew", "#!/bin/sh\necho hello\n")
        let working = try files.add("local", ClaudeCopyFiles.working("2.1.354"))

        XCTAssertEqual(try files.createCopies().findForSignIn().path, working)
    }

    func testWhenTheChosenCopyIsDeletedTheSameCallAnswersThroughAnother() throws {
        let chosen = try files.add("homebrew", ClaudeCopyFiles.working("2.1.355", email: "first@b.com"))
        let other = try files.add("local", ClaudeCopyFiles.working("2.1.354", email: "second@b.com"))
        let copies = files.createCopies()
        XCTAssertEqual(CLI.findStatus(from: copies)?.email, "first@b.com")

        try FileManager.default.removeItem(atPath: chosen)

        XCTAssertEqual(CLI.findStatus(from: copies)?.email, "second@b.com")
        let line = try XCTUnwrap(files.getLines("claudeCopy.chosen").last)
        XCTAssertEqual(line["path"], other)
        XCTAssertEqual(line["reason"], "\(chosen): it could not start: No such file or directory")
    }

    func testTheChoiceIsKeptBetweenCalls() throws {
        try files.add("local", ClaudeCopyFiles.working("2.1.354"))
        let copies = files.createCopies()

        for _ in 1...3 { XCTAssertNotNil(CLI.findStatus(from: copies)) }

        XCTAssertEqual(files.searches, 1)
    }

    func testBeingLoggedOutNeitherChoosesAgainNorRunsTwice() throws {
        let count = files.folder.appendingPathComponent("count")
        try files.add("local", ClaudeCopyFiles.working(
            "2.1.354",
            status: "echo asked >> '\(count.path)'; echo '{\"loggedIn\": false}'; exit 1"
        ))

        XCTAssertNil(CLI.findStatus(from: files.createCopies()))

        XCTAssertEqual(try String(contentsOf: count, encoding: .utf8), "asked\n")
        XCTAssertEqual(files.searches, 1)
    }

    func testCodes126And127ChooseAgainAndRunTheCommandOnceMore() throws {
        for code in [126, 127] {
            let count = files.folder.appendingPathComponent("count-\(code)")
            files.paths = []
            files.searches = 0
            try files.add("copy-\(code)", ClaudeCopyFiles.working(
                "2.1.354",
                status: "echo asked >> '\(count.path)'; exit \(code)"
            ))

            XCTAssertNil(CLI.findStatus(from: files.createCopies()))

            XCTAssertEqual(try String(contentsOf: count, encoding: .utf8), "asked\nasked\n", "code \(code)")
            XCTAssertEqual(files.searches, 2, "code \(code)")
        }
    }

    func testAStatusThatHangsEndsAtTheLimitAndIsNotAskedAgainAtOnce() throws {
        let path = try files.add("local", ClaudeCopyFiles.working("2.1.354", status: "exec sleep 60"))
        let copies = files.createCopies(ClaudeCopyLimits(command: 1))

        XCTAssertNil(CLI.findStatus(from: copies))
        XCTAssertNil(CLI.findStatus(from: copies))

        XCTAssertEqual(files.searches, 2, "the first call chose twice; the second one did not start anything")
        XCTAssertEqual(files.getLines("claudeCopy.commandFailed"), [[
            "command": "auth status",
            "path": path,
            "reason": "timed out",
        ]])
    }

    func testAStatusThatWritesMuchToItsErrorsStillAnswers() throws {
        try files.add("local", ClaudeCopyFiles.working(
            "2.1.354",
            status: "head -c 200000 /dev/zero >&2; echo '{\"loggedIn\": true, \"email\": \"a@b.com\"}'"
        ))

        XCTAssertEqual(CLI.findStatus(from: files.createCopies())?.email, "a@b.com")
    }

    func testAFailedSearchIsNotRepeatedByTheStatusButASignInLooksAgain() throws {
        let path = try files.add("local", ClaudeCopyFiles.stub)
        let copies = files.createCopies()
        XCTAssertNil(CLI.findStatus(from: copies))
        XCTAssertNil(CLI.findStatus(from: copies))
        XCTAssertEqual(files.searches, 1, "every opening of the menu asks for the status")

        try files.add("local", ClaudeCopyFiles.working("2.1.354"))

        XCTAssertEqual(try copies.findForSignIn().path, path)
        XCTAssertEqual(CLI.findStatus(from: copies)?.email, "a@b.com", "and the status uses what the sign-in found")
    }

    func testAFailedSearchIsRepeatedOnceItIsOld() throws {
        try files.add("local", ClaudeCopyFiles.stub)
        let copies = files.createCopies(ClaudeCopyLimits(failureKept: .zero))
        XCTAssertNil(CLI.findStatus(from: copies))

        try files.add("local", ClaudeCopyFiles.working("2.1.354"))

        XCTAssertEqual(CLI.findStatus(from: copies)?.email, "a@b.com", "without a restart and without a sign-in")
    }

    func testWhenNoCopyStartsTheRefusalNamesEachWithItsReason() throws {
        let stub = try files.add("homebrew", ClaudeCopyFiles.stub)
        let script = try files.add("local", ClaudeCopyFiles.withoutInterpreter)

        let refusal = try XCTUnwrap(getRefusal(files.createCopies()))

        guard case .cliDoesNotStart(let skipped) = refusal else { return XCTFail("\(refusal)") }
        XCTAssertEqual(skipped.map(\.path), [stub, script])
        let text = try XCTUnwrap(refusal.errorDescription)
        for copy in skipped { XCTAssertTrue(text.contains("\(copy.path): \(copy.reason)"), text) }
        XCTAssertTrue(text.contains("Reinstall Claude Code"), text)
    }

    func testWithoutAnyCopyTheRefusalIsTheOldOne() throws {
        let refusal = try XCTUnwrap(getRefusal(files.createCopies()))

        guard case .cliNotFound = refusal else { return XCTFail("\(refusal)") }
    }

    func testTheFolderOfTheChosenCopyIsFirstOnThePathOnce() {
        let environment = ClaudeCopy.createEnvironment(
            for: "/opt/homebrew/bin/claude",
            from: ["PATH": "/usr/bin:/opt/homebrew/bin:/bin", "HOME": "/h"]
        )

        XCTAssertEqual(environment, ["PATH": "/opt/homebrew/bin:/usr/bin:/bin", "HOME": "/h"])
    }

    func testCallsFromSeveralThreadsShareOneSearch() throws {
        try files.add("local", ClaudeCopyFiles.working("2.1.354"))
        let copies = files.createCopies()
        let lock = NSLock()
        var answers: [String?] = []

        DispatchQueue.concurrentPerform(iterations: 4) { _ in
            let email = CLI.findStatus(from: copies)?.email
            lock.lock()
            answers.append(email)
            lock.unlock()
        }

        XCTAssertEqual(answers, Array(repeating: "a@b.com", count: 4))
        XCTAssertEqual(files.searches, 1)
    }
}
