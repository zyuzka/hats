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

    private func getRefusal(_ copies: ClaudeCopies) -> SwitchError? {
        do {
            _ = try copies.findOutcome(of: ["auth", "status"])
            XCTFail("a copy answered")
            return nil
        } catch {
            return error as? SwitchError
        }
    }

    private func getNamed(_ copies: ClaudeCopies) -> [SkippedCopy] {
        guard let refusal = getRefusal(copies), case .cliDoesNotStart(let named) = refusal else {
            XCTFail("not a refusal that names copies")
            return []
        }
        return named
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
            SkippedCopy(path: paths[0], reason: "exit code 127"),
            SkippedCopy(path: paths[1], reason: "exit code 126"),
            SkippedCopy(path: paths[2], reason: "it was stopped by signal 9"),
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

    func testALateFailureGoesOnToTheCopyNobodyAskedYet() throws {
        let slow = files.folder.appendingPathComponent("slow").path
        let go = files.folder.appendingPathComponent("go").path
        try files.add("a", ClaudeCopyFiles.working("2.1.9", status: """
        if mkdir '\(slow)' 2>/dev/null; then while [ ! -e '\(go)' ]; do sleep 0.05; done; fi; exit 127
        """))
        try files.add("b", failing("2.1.8", "b"))
        try files.add("c", ClaudeCopyFiles.working("2.1.7", email: "third@b.com"))
        let copies = files.createCopies()
        let answered = expectation(description: "the slow call answered")
        DispatchQueue.global().async {
            XCTAssertEqual(CLI.findStatus(from: copies)?.email, "third@b.com")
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

        XCTAssertEqual(getAsked(), ["b"])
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
        XCTAssertTrue(named.first?.reason.hasPrefix("every user can change") == true, "\(named)")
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
            SkippedCopy(path: cut, reason: "its answer was longer than Hats reads, so it was cut off"),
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

    func testARefusalNamesBothLinks() throws {
        let script = try files.add("lib", createScript("2.1.354"))
        files.paths = []
        let links = [try files.addLink("first", to: script), try files.addLink("second", to: script)]

        let named = getNamed(files.createCopies())

        XCTAssertEqual(named.map(\.path), links)
        XCTAssertTrue(named.allSatisfy { $0.reason.hasPrefix("exit code 127") }, "\(named)")
    }

    func testAFileThatHungIsNotStartedThroughItsOtherLink() throws {
        let script = try files.add("lib", "#!/bin/sh\necho x >> '\(marker)'\nexec sleep 60\n")
        files.paths = []
        let links = [try files.addLink("first", to: script), try files.addLink("second", to: script)]

        let named = getNamed(files.createCopies(ClaudeCopyLimits(version: 2)))

        XCTAssertEqual(named, links.map { SkippedCopy(path: $0, reason: "timed out") })
        XCTAssertEqual(getAsked(), ["x"])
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

        guard case .cliNotFound = getRefusal(copies) else { return XCTFail("no copy is left") }
        XCTAssertNil(CLI.findStatus(from: copies))

        XCTAssertEqual(files.getLines("claudeCopy.commandFailed"), [[
            "command": "auth status",
            "path": path,
            "reason": "it could not start: No such file or directory",
        ]])
    }
}
