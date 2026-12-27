import XCTest
@testable import Hats

final class ClaudeCopyGapsTests: XCTestCase {
    private var files: ClaudeCopyFiles!

    override func setUpWithError() throws { files = try ClaudeCopyFiles() }

    override func tearDown() { files.removeAll() }

    private var marker: String { files.folder.appendingPathComponent("asked").path }

    private func getAsked() -> [String] {
        ((try? String(contentsOfFile: marker, encoding: .utf8)) ?? "").split(separator: "\n").map(String.init)
    }

    private func failing(_ version: String, _ name: String, _ end: String = "exit 127") -> String {
        ClaudeCopyFiles.working(version, status: "echo \(name) >> '\(marker)'; \(end)")
    }

    private func getNamed(_ copies: ClaudeCopies) -> [String] {
        XCTAssertNil(CLI.findStatus(from: copies))
        let line = files.getLines("claudeCopy.allFailed").last
        return line?["reasons"]?.components(separatedBy: "\n") ?? []
    }

    private func getSignInRefusal(_ copies: ClaudeCopies, after tried: [SkippedCopy] = []) -> [SkippedCopy] {
        do {
            XCTFail("chose \(try copies.findForSignIn(after: tried).path)")
        } catch SwitchError.cliDoesNotStart(let named) {
            return named
        } catch { XCTFail("\(error)") }
        return []
    }

    func testTheThirdCopyAnswersTheSecondRequest() throws {
        let first = try files.add("a", failing("2.1.9", "a"))
        let second = try files.add("b", failing("2.1.8", "b", "exit 126"))
        let third = try files.add("c", ClaudeCopyFiles.working("2.1.7"))
        let copies = files.createCopies()

        XCTAssertNil(CLI.findStatus(from: copies))
        XCTAssertEqual(getAsked(), ["a", "b"], "one request starts the command on two copies at most")
        XCTAssertEqual(CLI.findStatus(from: copies)?.email, "a@b.com")
        XCTAssertEqual(CLI.findStatus(from: copies)?.email, "a@b.com")

        XCTAssertEqual(getAsked(), ["a", "b"])
        XCTAssertEqual(copies.current?.path, third)
        XCTAssertEqual(files.getLines("claudeCopy.chosen").map { $0["reason"] }, [
            "no copy was chosen before",
            "\(first): exit code 127",
            "\(second): exit code 126",
        ])
    }

    func testWhenEveryCopyFailsTheRefusalNamesAllAndNothingStartsUntilItIsOld() throws {
        let paths = [
            try files.add("a", failing("2.1.9", "a")),
            try files.add("b", failing("2.1.8", "b", "exit 126")),
            try files.add("c", failing("2.1.7", "c", "kill -9 $$")),
        ]
        let copies = files.createCopies()

        _ = getNamed(copies)
        let named = getNamed(copies)
        let asked = getAsked()
        let searches = files.searches

        XCTAssertEqual(named, [
            "\(paths[0]): exit code 127",
            "\(paths[1]): exit code 126",
            "\(paths[2]): it was stopped by signal 9",
        ])
        XCTAssertEqual(Set(asked), ["a", "b", "c"])
        XCTAssertLessThanOrEqual(asked.count, 4)
        XCTAssertEqual(getNamed(copies), named)
        XCTAssertEqual(getAsked(), asked)
        XCTAssertEqual(files.searches, searches)
    }

    func testAThirdCopyThatRecoversIsReachedAfterTheRefusalIsOld() throws {
        try files.add("a", failing("2.1.9", "a"))
        try files.add("b", failing("2.1.8", "b"))
        try files.add("c", failing("2.1.7", "c"))
        let copies = files.createCopies(ClaudeCopyLimits(failureKept: .zero))
        for _ in 1...2 { XCTAssertNil(CLI.findStatus(from: copies)) }

        try files.add("c", ClaudeCopyFiles.working("2.1.7", email: "third@b.com"))
        let answers = (1...2).map { _ in CLI.findStatus(from: copies)?.email }

        XCTAssertEqual(answers.last, "third@b.com")
    }

    func testACopyThatFailedEarlierIsAskedBeforeTheOneThatJustFailed() throws {
        let first = try files.add("a", failing("2.1.7", "a"))
        try files.add("b", failing("2.1.6", "b"))
        try files.add("c", ClaudeCopyFiles.working("2.1.5"))
        let copies = files.createCopies()
        XCTAssertNil(CLI.findStatus(from: copies))
        XCTAssertNotNil(CLI.findStatus(from: copies))

        try files.add("a", ClaudeCopyFiles.working("2.1.7", email: "first@b.com"))
        try files.add("c", failing("2.1.99", "c"))

        XCTAssertEqual(CLI.findStatus(from: copies)?.email, "first@b.com")
        XCTAssertEqual(copies.current?.path, first)
    }

    func testAnAnswerRemovesTheMarkOfItsCopy() throws {
        let first = try files.add("a", failing("2.1.9", "a"))
        try files.add("b", ClaudeCopyFiles.working("2.1.8"))
        let copies = files.createCopies()
        XCTAssertNotNil(CLI.findStatus(from: copies))
        try files.add("a", ClaudeCopyFiles.working("2.1.9", email: "first@b.com"))
        try files.add("b", failing("2.1.8", "b"))
        XCTAssertEqual(CLI.findStatus(from: copies)?.email, "first@b.com")

        XCTAssertEqual(CLI.findStatus(from: copies)?.email, "first@b.com")

        XCTAssertEqual(copies.current?.path, first)
        XCTAssertEqual(files.searches, 3, "the copy that answered is asked again without a search")
    }

    func testALateAnswerRemovesTheMarkOfACopyThatIsNoLongerChosen() throws {
        let slow = files.folder.appendingPathComponent("slow").path
        let go = files.folder.appendingPathComponent("go").path
        let answer = "echo '{\"loggedIn\": true, \"email\": \"first@b.com\"}'"
        try files.add("a", ClaudeCopyFiles.working("2.1.9", status: """
        if [ -e '\(go)' ]; then \(answer); elif mkdir '\(slow)' 2>/dev/null; then
        while [ ! -e '\(go)' ]; do sleep 0.05; done; \(answer); else exit 127; fi
        """))
        try files.add("b", failing("2.1.8", "b"))
        try files.add("c", ClaudeCopyFiles.working("2.1.7"))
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

        XCTAssertEqual(CLI.findStatus(from: copies)?.email, "first@b.com")
    }

    private func askSlowly(_ copies: ClaudeCopies, expecting email: String?, during body: () throws -> Void) throws {
        let slow = files.folder.appendingPathComponent("slow").path
        let answered = expectation(description: "the slow call ended")
        DispatchQueue.global().async {
            XCTAssertEqual(CLI.findStatus(from: copies)?.email, email)
            answered.fulfill()
        }
        let started = XCTNSPredicateExpectation(
            predicate: NSPredicate { _, _ in FileManager.default.fileExists(atPath: slow) },
            object: nil
        )
        wait(for: [started], timeout: 8)
        try body()
        XCTAssertTrue(FileManager.default.createFile(atPath: slow + "/go", contents: nil))
        wait(for: [answered], timeout: 10)
    }

    private func failingSlowlyOnce(_ version: String, _ name: String) -> String {
        let slow = files.folder.appendingPathComponent("slow").path
        return ClaudeCopyFiles.working(version, status: """
        echo \(name) >> '\(marker)'
        if mkdir '\(slow)' 2>/dev/null; then while [ ! -e '\(slow)/go' ]; do sleep 0.05; done; fi; exit 127
        """)
    }

    func testALateFailureGoesOnToTheCopyNobodyAskedYet() throws {
        try files.add("a", failingSlowlyOnce("2.1.9", "a"))
        try files.add("b", failing("2.1.8", "b"))
        try files.add("c", ClaudeCopyFiles.working("2.1.7", email: "third@b.com"))
        let copies = files.createCopies()

        try askSlowly(copies, expecting: "third@b.com") { XCTAssertNil(CLI.findStatus(from: copies)) }

        XCTAssertEqual(getAsked(), ["a", "a", "b"])
    }

    func testALateFailureStartsNothingWhileTheRefusalOfAllIsKept() throws {
        try files.add("a", failingSlowlyOnce("2.1.9", "a"))
        try files.add("b", failing("2.1.8", "b"))
        let copies = files.createCopies()

        try askSlowly(copies, expecting: nil) { XCTAssertNil(CLI.findStatus(from: copies)) }

        XCTAssertEqual(getAsked(), ["a", "a", "b"])
        XCTAssertEqual(files.searches, 2)
    }

    func testALateSecondFailureDoesNotUndoTheChoiceOfASignIn() throws {
        try files.add("a", failing("2.1.9", "a"))
        try files.add("b", failingSlowlyOnce("2.1.8", "b"))
        let copies = files.createCopies()

        try askSlowly(copies, expecting: nil) {
            try files.add("a", ClaudeCopyFiles.working("2.1.9", email: "first@b.com"))
            _ = try copies.findForSignIn(after: [])
        }

        XCTAssertEqual(files.searches, 3)
        XCTAssertEqual(CLI.findStatus(from: copies)?.email, "first@b.com")
        XCTAssertEqual(files.searches, 3, "the choice of the sign-in is used without a new search")
    }

    func testAnAnswerEndsTheRoundSoAnOldMarkDoesNotCount() throws {
        try files.add("a", failing("2.1.9", "a"))
        try files.add("b", failing("2.1.8", "b"))
        try files.add("c", ClaudeCopyFiles.working("2.1.7", email: "third@b.com"))
        try files.add("d", ClaudeCopyFiles.working("2.1.6"))
        let copies = files.createCopies(ClaudeCopyLimits(failureKept: .zero))
        XCTAssertNil(CLI.findStatus(from: copies))
        XCTAssertEqual(CLI.findStatus(from: copies)?.email, "third@b.com")
        try files.add("a", ClaudeCopyFiles.working("2.1.9", email: "first@b.com"))
        try files.add("c", failing("2.1.7", "c"))

        XCTAssertEqual(CLI.findStatus(from: copies)?.email, "first@b.com")
    }

    func testTwoThreadsThatSeeTheOnlyCopyFailShareOneNewSearch() throws {
        try files.add("a", failing(
            "2.1.9",
            "a",
            "while [ $(wc -l < '\(marker)') -lt 2 ]; do sleep 0.05; done; exit 127"
        ))
        let copies = files.createCopies()
        _ = try copies.findForSignIn(after: [])
        files.searches = 0

        DispatchQueue.concurrentPerform(iterations: 2) { _ in XCTAssertNil(CLI.findStatus(from: copies)) }

        XCTAssertEqual(files.searches, 1)
    }

    func testCopiesThatComeBackAreChosenFromAfresh() throws {
        let first = try files.add("a", failing("2.1.9", "a"))
        let second = try files.add("b", ClaudeCopyFiles.working("2.1.8"))
        let copies = files.createCopies(ClaudeCopyLimits(failureKept: .zero))
        XCTAssertNotNil(CLI.findStatus(from: copies))
        for path in [first, second] { try FileManager.default.removeItem(atPath: path) }
        XCTAssertNil(CLI.findStatus(from: copies))

        try files.add("a", ClaudeCopyFiles.working("2.1.9", email: "first@b.com"))
        try files.add("b", ClaudeCopyFiles.working("2.1.8"))
        try files.add("c", ClaudeCopyFiles.working("2.1.7"))

        XCTAssertEqual(CLI.findStatus(from: copies)?.email, "first@b.com", "an old mark does not put it behind c")
    }

    func testASignInStartsTheSearchAfresh() throws {
        for isFinished in [false, true] {
            files.paths = []
            try files.add("a", failing("2.1.9", "a"))
            let second = try files.add("b", failing("2.1.8", "b"))
            try files.add("c", ClaudeCopyFiles.working("2.1.7"))
            let copies = files.createCopies()
            XCTAssertNil(CLI.findStatus(from: copies))
            let first = try files.add("a", ClaudeCopyFiles.working("2.1.9", email: "first@b.com"))
            try files.add("b", ClaudeCopyFiles.working("2.1.8", email: "second@b.com"))

            if isFinished {
                copies.forgetTheFailure()
                XCTAssertEqual(CLI.findStatus(from: copies)?.email, "second@b.com")
                XCTAssertEqual(copies.current?.path, second)
                try files.add("b", failing("2.1.8", "b"))
                XCTAssertEqual(CLI.findStatus(from: copies)?.email, "first@b.com", "no mark is left on it")
            } else {
                XCTAssertEqual(try copies.findForSignIn(after: []).path, first)
                XCTAssertEqual(CLI.findStatus(from: copies)?.email, "first@b.com")
                try files.add("a", failing("2.1.9", "a"))
                XCTAssertEqual(CLI.findStatus(from: copies)?.email, "second@b.com", "no mark is left on it")
            }
        }
    }

    func testACopyThatFailedAndThenCanBeChangedByEveryUserIsNotStartedAsTheLastResort() throws {
        let first = try files.add("a", failing("2.1.9", "a"))
        try files.add("b", failing("2.1.8", "b"))
        try files.add("c", failing("2.1.7", "c"))
        let copies = files.createCopies()
        XCTAssertNil(CLI.findStatus(from: copies))
        try FileManager.default.setAttributes([.posixPermissions: 0o777], ofItemAtPath: first)

        let named = getNamed(copies)

        XCTAssertEqual(getAsked().filter { $0 == "a" }.count, 1)
        XCTAssertTrue(named.first?.hasPrefix("\(first): every user can change") == true, "\(named)")
        XCTAssertEqual(named.count, 3)
    }

    private static let cutOff = "head -c 2000000 /dev/zero | tr '\\0' ' '; exit 0"

    func testAnAnswerThatWasCutOffIsTakenFromAnotherCopy() throws {
        let cut = try files.add("a", ClaudeCopyFiles.working("2.1.9", status: Self.cutOff))
        try files.add("b", ClaudeCopyFiles.working("2.1.8"))

        XCTAssertEqual(CLI.findStatus(from: files.createCopies())?.email, "a@b.com")
        XCTAssertEqual(
            files.getLines("claudeCopy.chosen").last?["reason"],
            "\(cut): its answer was longer than Hats reads, so it was cut off"
        )
    }

    func testTheOnlyCopyWithACutOffAnswerIsRefusedWithThatReason() throws {
        let cut = try files.add("a", ClaudeCopyFiles.working("2.1.9", status: Self.cutOff))

        XCTAssertEqual(getNamed(files.createCopies()), [
            "\(cut): its answer was longer than Hats reads, so it was cut off",
        ])
    }

    private func createScript(_ version: String) -> String {
        let text = ClaudeCopyFiles.working(version)
            .replacingOccurrences(of: "#!/bin/sh", with: "#!/usr/bin/env hats-node")
        return text + "echo \"$0\" >> '\(marker)'\n"
    }

    func testAScriptIsStartedThroughTheLinkThatHasItsInterpreterBesideIt() throws {
        let script = try files.add("lib", createScript("2.1.354"))
        files.paths = []
        try files.addLink("first", to: script)
        let second = try files.addLink("second", to: script)
        try files.addTool("hats-node", in: "second")
        let copies = files.createCopies()

        XCTAssertEqual(try copies.findForSignIn(after: []).path, second)
        XCTAssertEqual(CLI.findStatus(from: copies)?.email, "a@b.com")
    }

    func testTheSecondLinkIsNotStartedWhenTheFirstWorks() throws {
        let script = try files.add("lib", createScript("2.1.354"))
        files.paths = []
        let first = try files.addLink("first", to: script)
        try files.addLink("second", to: script)
        for place in ["first", "second"] { try files.addTool("hats-node", in: place) }
        let copies = files.createCopies()

        XCTAssertEqual(CLI.findStatus(from: copies)?.email, "a@b.com")

        XCTAssertEqual(getAsked(), [first, first], "its version and its status")
    }

    private func addTwoLinks(to script: String) throws -> [String] {
        let file = try files.add("lib", script)
        files.paths = []

        return [try files.addLink("first", to: file), try files.addLink("second", to: file)]
    }

    func testARefusalNamesAFileOnceWithTheLinkTriedLast() throws {
        let links = try addTwoLinks(to: createScript("2.1.354"))
        let copies = files.createCopies()

        let named = getSignInRefusal(copies)

        XCTAssertEqual(named.map(\.path), [links[1]])
        XCTAssertTrue(named[0].text.hasPrefix("\(links[1]): exit code 127"), "\(named)")
        XCTAssertTrue(named[0].text.contains("; \(links[0]): exit code 127"), "\(named)")
        XCTAssertEqual(files.getLines("claudeCopy.skipped"), [["path": links[1], "reason": named[0].everyReason]])
        let first = SkippedCopy(path: links[0], reason: "exit code 127", couldNotStart: true)
        XCTAssertEqual(getSignInRefusal(copies, after: [first]).map(\.path), [links[1]])
    }

    func testAFileThatHungOrWasStoppedIsNotStartedThroughItsOtherLink() throws {
        for (end, reason) in [("exec sleep 60", "timed out"), ("kill -9 $$", "it was stopped by signal 9")] {
            try? FileManager.default.removeItem(at: files.folder)
            let links = try addTwoLinks(to: "#!/bin/sh\necho x >> '\(marker)'\n\(end)\n")

            let named = getSignInRefusal(files.createCopies(ClaudeCopyLimits(version: 2)))

            XCTAssertEqual(named.map(\.text), ["\(links[0]): \(reason)"])
            XCTAssertEqual(getAsked(), ["x"])
        }
    }

    func testASignInGoesToTheNextLinkOnlyWhenTheFirstCouldNotStart() throws {
        let links = try addTwoLinks(to: ClaudeCopyFiles.working("2.1.9"))
        let other = try files.add("other", ClaudeCopyFiles.working("2.1.8"))
        let copies = files.createCopies()
        func choose(_ couldNotStart: Bool) throws -> String {
            let failed = SkippedCopy(path: links[0], reason: "it failed", couldNotStart: couldNotStart)
            return try copies.findForSignIn(after: [failed]).path
        }

        XCTAssertEqual(try choose(true), links[1])
        XCTAssertEqual(try choose(false), other)
        let both = links.map { SkippedCopy(path: $0, reason: "it failed", couldNotStart: true) }
        XCTAssertEqual(try copies.findForSignIn(after: both).path, other)
    }

    func testALinkThatWasPassedOverIsNotTriedAgainByTheSignIn() throws {
        let links = try addTwoLinks(to: createScript("2.1.9"))
        try files.addTool("hats-node", in: "second")
        let copies = files.createCopies()
        XCTAssertEqual(try copies.findForSignIn(after: []).path, links[1])
        try files.addTool("hats-node", in: "first")

        let failed = SkippedCopy(path: links[1], reason: "it could not start", couldNotStart: true)

        XCTAssertEqual(getSignInRefusal(copies, after: [failed]), [failed])
    }

    func testAnotherCopyIsAskedBeforeTheOtherLinkToTheOneThatFailed() throws {
        let script = try files.add("lib", failing("2.1.9", "linked"))
        files.paths = []
        try files.addLink("first", to: script)
        try files.addLink("second", to: script)
        try files.add("other", ClaudeCopyFiles.working("2.1.8"))

        XCTAssertEqual(CLI.findStatus(from: files.createCopies())?.email, "a@b.com")
        XCTAssertEqual(getAsked(), ["linked"])
    }

    func testTheLastCopyThatWasDeletedIsNamedInTheJournal() throws {
        let path = try files.add("a", ClaudeCopyFiles.working("2.1.354"))
        let copies = files.createCopies()
        XCTAssertNotNil(CLI.findStatus(from: copies))
        try FileManager.default.removeItem(atPath: path)

        for _ in 1...2 { XCTAssertNil(CLI.findStatus(from: copies)) }

        XCTAssertEqual(files.getLines("claudeCopy.commandFailed"), [[
            "command": "auth status",
            "path": path,
            "reason": "it could not start: No such file or directory",
        ]])
    }

    private func pause(_ seconds: TimeInterval) { Thread.sleep(forTimeInterval: seconds) }

    func testANewerCopyThatRecoveredIsTakenAgainAfterThePause() throws {
        try files.add("a", failing("2.1.9", "a"))
        try files.add("b", ClaudeCopyFiles.working("2.1.8"))
        try files.add("c", ClaudeCopyFiles.working("2.1.7", email: "third@b.com"))
        let copies = files.createCopies(ClaudeCopyLimits(failureKept: .milliseconds(500)))
        XCTAssertNotNil(CLI.findStatus(from: copies))
        try files.add("a", ClaudeCopyFiles.working("2.1.9", email: "first@b.com"))
        try files.add("b", failing("2.1.8", "b"))
        pause(0.6)

        XCTAssertEqual(CLI.findStatus(from: copies)?.email, "first@b.com")
    }

    func testTheThirdCopyIsReachedThoughTheRequestsAreFarApart() throws {
        for (isRecovered, expected) in [(false, "third@b.com"), (true, "first@b.com")] {
            files.paths = []
            try files.add("a", failing("2.1.9", "a"))
            try files.add("b", failing("2.1.8", "b"))
            try files.add("c", ClaudeCopyFiles.working("2.1.7", email: "third@b.com"))
            let copies = files.createCopies(ClaudeCopyLimits(failureKept: .zero))
            XCTAssertNil(CLI.findStatus(from: copies))
            if isRecovered { try files.add("a", ClaudeCopyFiles.working("2.1.9", email: "first@b.com")) }

            XCTAssertEqual(CLI.findStatus(from: copies)?.email, expected)
        }
    }

    func testAfterARefusalOfAllTheNewestIsAskedFirst() throws {
        let first = try files.add("a", failing("2.1.9", "a"))
        let second = try files.add("b", failing("2.1.8", "b"))
        let copies = files.createCopies(ClaudeCopyLimits(failureKept: .zero))
        XCTAssertEqual(getNamed(copies), ["\(first): exit code 127", "\(second): exit code 127"])
        try files.add("a", ClaudeCopyFiles.working("2.1.9", email: "first@b.com"))
        try files.add("b", ClaudeCopyFiles.working("2.1.8"))

        XCTAssertEqual(CLI.findStatus(from: copies)?.email, "first@b.com")
    }

    func testACopyThatDisappearedLosesItsMarkAndTheOthersKeepTheirs() throws {
        for (isBack, expected) in [(true, "first@b.com"), (false, "fourth@b.com")] {
            files.paths = []
            let first = try files.add("a", failing("2.1.9", "a"))
            try files.add("b", ClaudeCopyFiles.working("2.1.8"))
            try files.add("c", ClaudeCopyFiles.working("2.1.7"))
            try files.add("d", ClaudeCopyFiles.working("2.1.6", email: "fourth@b.com"))
            let copies = files.createCopies()
            XCTAssertNotNil(CLI.findStatus(from: copies))
            try FileManager.default.removeItem(atPath: first)
            try files.add("b", failing("2.1.8", "b"))
            XCTAssertNotNil(CLI.findStatus(from: copies))
            if isBack { try files.add("a", ClaudeCopyFiles.working("2.1.9", email: "first@b.com")) }
            try files.add("b", ClaudeCopyFiles.working("2.1.8", email: "second@b.com"))
            try files.add("c", failing("2.1.7", "c"))

            XCTAssertEqual(CLI.findStatus(from: copies)?.email, expected)
        }
    }

    func testASecondThreadNeitherChangesNorProlongsTheCommonRefusal() throws {
        let wait = "while [ $(wc -l < '\(marker)') -lt 2 ]; do sleep 0.05; done; exit 127"
        let late = files.folder.appendingPathComponent("late").path
        let first = try files.add("a", failing("2.1.9", "a", wait))
        let second = try files.add("b", ClaudeCopyFiles.working("2.1.8", status: """
        if mkdir '\(late)' 2>/dev/null; then while [ ! -e '\(late)/2' ]; do sleep 0.05; done; exit 127; fi
        touch '\(late)/2'; sleep 2; exit 126
        """))
        let copies = files.createCopies(ClaudeCopyLimits(failureKept: .seconds(3)))
        _ = try copies.findForSignIn(after: [])
        let lock = NSLock()
        var ends: [Date] = []
        DispatchQueue.concurrentPerform(iterations: 2) { _ in
            XCTAssertNil(CLI.findStatus(from: copies))
            lock.lock()
            ends.append(Date())
            lock.unlock()
        }
        XCTAssertEqual(files.getLines("claudeCopy.allFailed").map { $0["reasons"] }, [
            "\(first): exit code 127\n\(second): exit code 127",
        ])
        let refused = try XCTUnwrap(ends.min())
        XCTAssertGreaterThan(try XCTUnwrap(ends.max()).timeIntervalSince(refused), 1, "the second thread ended later")
        try files.add("a", ClaudeCopyFiles.working("2.1.9", email: "first@b.com"))
        try files.add("b", ClaudeCopyFiles.working("2.1.8"))
        XCTAssertNil(CLI.findStatus(from: copies), "the refusal is still kept")
        pause(max(0, refused.addingTimeInterval(3.3).timeIntervalSinceNow))

        XCTAssertEqual(CLI.findStatus(from: copies)?.email, "first@b.com")
    }

    func testOneRequestWaitsForAHungVersionOnce() throws {
        let hung = try files.add("a", "#!/bin/sh\necho hung >> '\(marker)'\nexec sleep 60\n")
        try files.add("b", failing("2.1.8", "b"))
        let copies = files.createCopies(ClaudeCopyLimits(version: 2))

        let named = getNamed(copies)

        XCTAssertEqual(files.searches, 2)
        XCTAssertEqual(getAsked(), ["hung", "b", "b"])
        XCTAssertEqual(named.first, "\(hung): timed out")
    }

    func testAWholeAnswerIsTakenThoughTheOutputWasCutOff() throws {
        let answer = "echo '{\"loggedIn\": true, \"email\": \"first@b.com\"}'"
        for more in ["head -c 2000000 /dev/zero >&2", "sleep 60 &"] {
            files.paths = []
            let first = try files.add("a", ClaudeCopyFiles.working("2.1.9", status: "\(answer); \(more)"))
            try files.add("b", failing("2.1.8", "b", "exit 0"))
            let copies = files.createCopies(ClaudeCopyLimits(command: 2))

            XCTAssertEqual(CLI.findStatus(from: copies)?.email, "first@b.com", more)

            XCTAssertEqual(copies.current?.path, first)
            XCTAssertEqual(getAsked(), [])
        }
    }

    private func failingThrough(_ links: String...) -> String {
        let cases = links.map { "*/\($0)/claude) exit 127 ;;" }.joined(separator: " ")
        return ClaudeCopyFiles.working("2.1.9", email: "linked@b.com", status: """
        echo "$0" >> '\(marker)'; case "$0" in \(cases) esac
        echo '{"loggedIn": true, "email": "linked@b.com"}'
        """)
    }

    func testTheNextLinkGetsItsTurnWhenTheFirstCannotStartTheCommand() throws {
        let links = try addTwoLinks(to: failingThrough("first"))
        let copies = files.createCopies()

        XCTAssertEqual(CLI.findStatus(from: copies)?.email, "linked@b.com")
        XCTAssertEqual(getAsked(), links)
    }

    func testTheNextLinkGetsItsTurnAtTheNextRequestWhenAnotherCopyFailedToo() throws {
        let links = try addTwoLinks(to: failingThrough("first"))
        try files.add("other", failing("2.1.8", "other"))
        let copies = files.createCopies()

        XCTAssertNil(CLI.findStatus(from: copies))
        XCTAssertEqual(CLI.findStatus(from: copies)?.email, "linked@b.com")

        XCTAssertEqual(getAsked(), [links[0], "other", links[1]])
    }

    func testWhenEveryLinkFailsTheCommandTheRefusalKeepsEachReasonAndNothingStartsAgain() throws {
        let links = try addTwoLinks(to: failingThrough("first", "second"))
        let copies = files.createCopies()

        XCTAssertEqual(getNamed(copies), ["\(links[1]): exit code 127; \(links[0]): exit code 127"])
        XCTAssertNil(CLI.findStatus(from: copies))
        XCTAssertEqual(getAsked(), links)
    }

    func testTheReasonOfALinkThatWasPassedOverIsKept() throws {
        let script = failingThrough("second").replacingOccurrences(of: "#!/bin/sh", with: "#!/usr/bin/env hats-node")
        let links = try addTwoLinks(to: script)
        try files.addTool("hats-node", in: "second")
        let copies = files.createCopies()

        let named = getNamed(copies)

        XCTAssertEqual(named.count, 1)
        XCTAssertTrue(named.first?.hasPrefix("\(links[1]): exit code 127; \(links[0]): exit code 127") == true, "\(named)")
        XCTAssertEqual(files.getLines("claudeCopy.skipped").map { $0["path"] }, [links[0]])
        XCTAssertEqual(try copies.findForSignIn(after: []).skipped.map(\.path), [links[0]])
    }

    func testAFileRetriedFromItsFirstLinkHasNoUntriedLinkLeft() {
        let cli = InstalledCLI(file: "/f", links: ["/1/claude", "/2/claude"])
        let tries = cli.links.map { SkippedCopy(path: $0, reason: "exit code 127", couldNotStart: true) }

        XCTAssertEqual(cli.findUntried(after: [tries[0]])?.links, ["/2/claude"])
        XCTAssertNil(cli.findUntried(after: [tries[0].createEntry(following: tries[1])]))
    }

    func testTheRefusalKeepsTheCommandOfOneLinkAndTheVersionOfTheNext() throws {
        let script = failingThrough("first").replacingOccurrences(
            of: "#!/bin/sh\n",
            with: "#!/bin/sh\ncase \"$0\" in */second/claude) exit 126 ;; esac\n"
        )
        let links = try addTwoLinks(to: script)
        let other = try files.add("other", failing("2.1.8", "other"))
        let copies = files.createCopies()
        XCTAssertNil(CLI.findStatus(from: copies))

        XCTAssertEqual(getNamed(copies), [
            "\(links[1]): exit code 126; \(links[0]): exit code 127",
            "\(other): exit code 127",
        ])
    }
}
