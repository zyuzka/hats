import XCTest
@testable import Hats

final class ClaudeCopiesTests: XCTestCase {
    private var files: ClaudeCopyFiles!

    override func setUpWithError() throws { files = try ClaudeCopyFiles() }

    override func tearDown() { files.removeAll() }

    private func getRefusal(_ copies: ClaudeCopies) -> SwitchError? {
        do {
            let copy = try copies.findForSignIn(after: [])
            XCTFail("chose \(copy.path)")
            return nil
        } catch {
            return error as? SwitchError
        }
    }

    func testOfTwoWorkingCopiesTheNewestIsTaken() throws {
        try files.add("homebrew", ClaudeCopyFiles.working("2.1.99"))
        let newest = try files.add("local", ClaudeCopyFiles.working("2.1.354"))

        XCTAssertEqual(try files.createCopies().findForSignIn(after: []).path, newest)
    }

    func testOfTwoCopiesOfOneVersionTheFirstOfTheListIsTaken() throws {
        let first = try files.add("homebrew", ClaudeCopyFiles.working("2.1.354"))
        try files.add("local", ClaudeCopyFiles.working("2.1.354"))

        XCTAssertEqual(try files.createCopies().findForSignIn(after: []).path, first)
    }

    func testAStubIsSkippedAndTheWornHatIsKnown() throws {
        let stub = try files.add("homebrew", ClaudeCopyFiles.stub)
        let working = try files.add("local", ClaudeCopyFiles.working("2.1.354"))
        let copies = files.createCopies()

        XCTAssertEqual(CLI.findStatus(from: copies)?.email, "a@b.com")
        XCTAssertEqual(try copies.findForSignIn(after: []).path, working)
        XCTAssertEqual(try copies.findForSignIn(after: []).path, working)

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

        XCTAssertEqual(try files.createCopies().findForSignIn(after: []).path, working)
        let line = try XCTUnwrap(files.getLines("claudeCopy.skipped").first)
        XCTAssertEqual(line["path"], script)
        XCTAssertTrue(line["reason"]?.hasPrefix("exit code 127") == true, "\(line)")
    }

    func testACopyThatHangsIsSkippedAtTheLimit() throws {
        let hung = try files.add("homebrew", "#!/bin/sh\nexec sleep 60\n")
        let working = try files.add("local", ClaudeCopyFiles.working("2.1.354"))

        XCTAssertEqual(try files.createCopies(ClaudeCopyLimits(version: 2)).findForSignIn(after: []).path, working)
        XCTAssertEqual(files.getLines("claudeCopy.skipped"), [["path": hung, "reason": "timed out"]])
    }

    func testACopyThatSaysNoReadableVersionIsTakenOnlyWhenNoOtherAnswers() throws {
        let unnumbered = try files.add("homebrew", ClaudeCopyFiles.working("hello"))
        XCTAssertEqual(try files.createCopies().findForSignIn(after: []).path, unnumbered)
        XCTAssertEqual(files.getLines("claudeCopy.skipped"), [])

        let working = try files.add("local", ClaudeCopyFiles.working("0.1"))

        XCTAssertEqual(try files.createCopies().findForSignIn(after: []).path, working)
    }

    func testACopyFromThePathIsStartedOnlyWhenNoKnownFolderAnswers() throws {
        let marker = files.folder.appendingPathComponent("started").path
        let known = try files.add(".local/bin", ClaudeCopyFiles.working("2.1.354"))
        let onPath = try files.add("elsewhere", "#!/bin/sh\necho x >> '\(marker)'\necho 99.0.0\n")
        let copies = files.createCopies()

        XCTAssertEqual(try copies.findForSignIn(after: []).path, known)
        XCTAssertFalse(FileManager.default.fileExists(atPath: marker), "nobody needed the copy on PATH")

        try files.add(".local/bin", ClaudeCopyFiles.stub)
        XCTAssertEqual(try copies.findForSignIn(after: []).path, onPath)
    }

    func testACopyEveryUserCanChangeIsNeverStarted() throws {
        let marker = files.folder.appendingPathComponent("started").path
        let open = try files.add("homebrew", "#!/bin/sh\necho x >> '\(marker)'\necho 99.0.0\n")
        try FileManager.default.setAttributes([.posixPermissions: 0o777], ofItemAtPath: open)
        let safe = try files.add("local", ClaudeCopyFiles.working("2.1.354"))

        XCTAssertEqual(try files.createCopies().findForSignIn(after: []).path, safe)

        XCTAssertFalse(FileManager.default.fileExists(atPath: marker))
        let line = try XCTUnwrap(files.getLines("claudeCopy.skipped").first)
        XCTAssertEqual(line["path"], open)
        XCTAssertTrue(line["reason"]?.hasPrefix("every user can change") == true, "\(line)")
    }

    func testAChosenCopyThatEveryUserCanChangeLaterIsNotStartedAgain() throws {
        let answer = "echo '{\"loggedIn\": true, \"email\": \"first@b.com\"}'"
        let chosen = try files.add("homebrew", ClaudeCopyFiles.working("2.1.355", status: answer))
        try files.add("local", ClaudeCopyFiles.working("2.1.354"))
        let copies = files.createCopies()
        XCTAssertEqual(CLI.findStatus(from: copies)?.email, "first@b.com")

        try FileManager.default.setAttributes([.posixPermissions: 0o777], ofItemAtPath: chosen)

        XCTAssertEqual(CLI.findStatus(from: copies)?.email, "a@b.com")
    }

    func testASuccessfulSignInLetsTheStatusBeAskedAtOnce() throws {
        try files.add("local", ClaudeCopyFiles.working("2.1.354", status: "exit 127"))
        let copies = files.createCopies()
        XCTAssertNil(CLI.findStatus(from: copies))
        try files.add("local", ClaudeCopyFiles.working("2.1.354"))
        XCTAssertNil(CLI.findStatus(from: copies), "the failure is remembered")

        copies.forgetTheFailure()

        XCTAssertEqual(CLI.findStatus(from: copies)?.email, "a@b.com")
    }

    func testAnAnswerOfTheCurrentCopyClearsTheFailureAnotherCallRemembered() throws {
        let slow = files.folder.appendingPathComponent("slow").path
        let go = files.folder.appendingPathComponent("go").path
        let answer = "echo '{\"loggedIn\": true, \"email\": \"a@b.com\"}'"
        try files.add("local", ClaudeCopyFiles.working("2.1.354", status: """
        if [ -e '\(go)' ]; then \(answer); elif mkdir '\(slow)' 2>/dev/null; then
        while [ ! -e '\(go)' ]; do sleep 0.05; done; \(answer); else exit 127; fi
        """))
        let copies = files.createCopies()
        let answered = expectation(description: "the slow call answered")
        DispatchQueue.global().async {
            XCTAssertNotNil(CLI.findStatus(from: copies))
            answered.fulfill()
        }
        let started = XCTNSPredicateExpectation(
            predicate: NSPredicate { _, _ in FileManager.default.fileExists(atPath: slow) },
            object: nil
        )
        wait(for: [started], timeout: 8)
        XCTAssertNil(CLI.findStatus(from: copies))

        XCTAssertTrue(FileManager.default.createFile(atPath: go, contents: nil))
        wait(for: [answered], timeout: 10)

        XCTAssertNotNil(CLI.findStatus(from: copies))
    }

    func testAReasonIsCutTo300Characters() {
        let refusal = SwitchError.cliDoesNotStart([SkippedCopy(path: "/a", reason: String(repeating: "x", count: 9_000), couldNotStart: false)])

        XCTAssertEqual(refusal.errorDescription?.filter { $0 == "x" }.count, 300)
    }

    func testAVersionWithALetterOrASuffixIsRead() {
        for said in ["2.1.354", "v2.1.354", "2.1.354-beta.1", "v2.1.354+build.7"] {
            XCTAssertEqual(ClaudeCopy.findVersion(in: said + " (Claude Code)\n"), [2, 1, 354], said)
        }
        for said in ["", "hello", "v", "-1"] { XCTAssertNil(ClaudeCopy.findVersion(in: said), said) }
    }

    func testACopyWhoseCommandFailsGivesWayToAnotherThoughItIsNewer() throws {
        for status in ["exit 127", "kill -9 $$"] {
            files.paths = []
            try files.add("homebrew", ClaudeCopyFiles.working("2.1.355", status: status))
            let other = try files.add("local", ClaudeCopyFiles.working("2.1.354", email: "second@b.com"))
            let copies = files.createCopies()

            XCTAssertEqual(CLI.findStatus(from: copies)?.email, "second@b.com", status)
            XCTAssertEqual(files.getLines("claudeCopy.chosen").last?["path"], other, status)
        }
    }

    func testASignInNeverGetsACopyItHasTriedAndTheStatusKeepsWorking() throws {
        let stub = try files.add("usr", ClaudeCopyFiles.stub)
        let first = SkippedCopy(path: try files.add("homebrew", ClaudeCopyFiles.working("2.1.355")), reason: "one", couldNotStart: false)
        let second = SkippedCopy(path: try files.add("local", ClaudeCopyFiles.working("2.1.354")), reason: "two", couldNotStart: false)
        let copies = files.createCopies()

        XCTAssertEqual(try copies.findForSignIn(after: [first]).path, second.path)
        XCTAssertThrowsError(try copies.findForSignIn(after: [first, second])) {
            guard case SwitchError.cliDoesNotStart(let named) = $0 else { return XCTFail("\($0)") }
            XCTAssertEqual(named.map(\.path), [first.path, second.path, stub])
        }
        XCTAssertEqual(CLI.findStatus(from: copies)?.email, "a@b.com", "a login that cannot start says nothing of it")
    }

    func testACopyRunsWithTheInterpreterThatLiesOnlyBesideIt() throws {
        let path = try files.add(
            "homebrew",
            ClaudeCopyFiles.working("2.1.354").replacingOccurrences(of: "#!/bin/sh", with: "#!/usr/bin/env hats-node")
        )
        let node = URL(fileURLWithPath: path).deletingLastPathComponent().appendingPathComponent("hats-node")
        try "#!/bin/sh\nexec /bin/sh \"$@\"\n".write(to: node, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: node.path)
        let copies = files.createCopies()

        XCTAssertEqual(try copies.findForSignIn(after: []).path, path)
        XCTAssertEqual(CLI.findStatus(from: copies)?.email, "a@b.com")
    }

    func testTheSameTroubleAfterARecoveryIsWrittenAgain() throws {
        let copies = files.createCopies(ClaudeCopyLimits(failureKept: .zero))
        for status in ["exit 127", nil, "exit 127"] {
            try files.add("local", ClaudeCopyFiles.working("2.1.354", status: status))
            _ = CLI.findStatus(from: copies)
        }

        XCTAssertEqual(files.getLines("claudeCopy.commandFailed").count, 2)
    }

    func testTwoThreadsThatSeeTheSameCopyFailShareOneNewSearch() throws {
        let askers = files.folder.appendingPathComponent("askers").path
        try files.add("homebrew", ClaudeCopyFiles.working(
            "2.1.355",
            status: "echo x >> '\(askers)'; "
                + "while [ $(wc -l < '\(askers)') -lt 2 ]; do sleep 0.05; done; exit 127"
        ))
        try files.add("local", ClaudeCopyFiles.working("2.1.354", email: "second@b.com"))
        let copies = files.createCopies()
        _ = try copies.findForSignIn(after: [])
        files.searches = 0
        let lock = NSLock()
        var answers: [String?] = []

        DispatchQueue.concurrentPerform(iterations: 2) { _ in
            let email = CLI.findStatus(from: copies)?.email
            lock.lock()
            answers.append(email)
            lock.unlock()
        }

        XCTAssertEqual(answers, ["second@b.com", "second@b.com"])
        XCTAssertEqual(try String(contentsOfFile: askers, encoding: .utf8), "x\nx\n", "both saw the copy fail")
        XCTAssertEqual(files.searches, 1)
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

        XCTAssertEqual(CLI.findStatus(from: files.createCopies())?.loggedIn, false)

        XCTAssertEqual(try String(contentsOf: count, encoding: .utf8), "asked\n")
        XCTAssertEqual(files.searches, 1)
    }

    func testOnlyCode1WithNobodyLoggedInIsAnAnswer() throws {
        for (answer, code) in [("false", 2), ("true", 1), ("nonsense", 1)] {
            try files.add("local", ClaudeCopyFiles.working(
                "2.1.358",
                status: "echo '{\"loggedIn\": \(answer), \"email\": \"a@b.com\"}'; exit \(code)"
            ))

            XCTAssertNil(CLI.findStatus(from: files.createCopies()), "\(answer) \(code)")
        }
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

        XCTAssertEqual(try copies.findForSignIn(after: []).path, path)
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
