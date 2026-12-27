import AppKit
import XCTest
@testable import Hats

final class CodexPluginTargetTests: XCTestCase {
    private let shellKey = FakePluginWorld.key(FakePluginWorld.shell, ["-lc", CodexPluginTargets.printPath])

    func testCodexInAKnownFolderIsFoundWithoutAShell() {
        let fake = FakePluginWorld()
        fake.addCodex("/usr/local/bin/codex")

        let target = CodexPluginTargets.find(in: fake.world())

        XCTAssertEqual(target?.cli, "/usr/local/bin/codex")
        XCTAssertEqual(target?.environment["PATH"], "/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin",
                       "codex is a node script: its own folder comes first so env finds node")
        XCTAssertEqual(target?.codexHome, "/Users/someone/.codex")
        XCTAssertEqual(target?.environment["CODEX_HOME"], "/Users/someone/.codex")
        XCTAssertEqual(fake.commands, ["/usr/local/bin/codex --version"])
        XCTAssertEqual(fake.runs.first?.environment["PATH"], target?.environment["PATH"],
                       "the question goes out with the PATH the later commands get")
    }

    func testACodexThatDoesNotAnswerIsSkippedForTheNextOne() {
        let fake = FakePluginWorld()
        fake.addCodex("/usr/local/bin/codex")
        fake.executables.insert("/opt/homebrew/bin/codex")
        fake.answers["/opt/homebrew/bin/codex --version"] =
            PluginCommandOutcome(end: .notStarted("Exec format error"))
        var lines: [[String: String]] = []
        let notes = SkippedCopyNotes(operation: "codexCopy.skipped") { _, details in lines.append(details) }

        let targets = (1...2).map { _ in CodexPluginTargets.find(in: fake.world(), notes: notes) }

        XCTAssertEqual(targets.map { $0?.cli }, ["/usr/local/bin/codex", "/usr/local/bin/codex"])
        XCTAssertEqual(lines, [[
            "path": "/opt/homebrew/bin/codex",
            "reason": "it could not start: Exec format error",
        ]], "one line for the skipped copy, however often Hats looks")
    }

    func testACodexThatDoesNotAnswerSendsTheSearchToTheLoginShell() {
        let fake = FakePluginWorld()
        fake.executables = ["/opt/homebrew/bin/codex"]
        fake.addCodex("/n/bin/codex")
        fake.answers[shellKey] = FakePluginWorld.printed("\n__HATS_PATH__/n/bin:/usr/bin")

        XCTAssertEqual(CodexPluginTargets.find(in: fake.world())?.cli, "/n/bin/codex")
    }

    func testACodexThatAnswersOnTheShellPathWritesNoLine() {
        let fake = FakePluginWorld()
        fake.executables = ["/opt/homebrew/bin/codex"]
        fake.answers[shellKey] = FakePluginWorld.printed("\n__HATS_PATH__/opt/homebrew/bin:/n/bin")
        let version = "/opt/homebrew/bin/codex --version"
        var lines: [[String: String]] = []
        let notes = SkippedCopyNotes(operation: "codexCopy.skipped") { _, details in lines.append(details) }

        for _ in 1...2 {
            fake.queue(version, [FakePluginWorld.printed("", code: 127), FakePluginWorld.printed("codex-cli 1.0.0")])
            let target = CodexPluginTargets.find(in: fake.world(), notes: notes)
            XCTAssertEqual(target?.environment["PATH"], "/opt/homebrew/bin:/n/bin", "the PATH it answered with")
        }

        XCTAssertEqual(lines, [])
    }

    func testACodexThatHungIsNotAskedAgainInTheSameLook() {
        let fake = FakePluginWorld()
        fake.executables = ["/opt/homebrew/bin/codex"]
        fake.answers[shellKey] = FakePluginWorld.printed("\n__HATS_PATH__/opt/homebrew/bin:/n/bin")
        let version = "/opt/homebrew/bin/codex --version"
        fake.answers[version] = PluginCommandOutcome(end: .timedOut)
        var lines: [[String: String]] = []
        let notes = SkippedCopyNotes(operation: "codexCopy.skipped") { _, details in lines.append(details) }

        _ = CodexPluginTargets.find(in: fake.world(), notes: notes)

        XCTAssertEqual(fake.commands.filter { $0 == version }.count, 1)
        XCTAssertEqual(lines, [["path": "/opt/homebrew/bin/codex", "reason": "timed out"]])
    }

    func testTheOnlyCodexThatHungIsNotStartedForTheListAndTheRowSaysWhy() {
        let fake = FakePluginWorld()
        fake.executables = ["/opt/homebrew/bin/codex"]
        fake.answers["/opt/homebrew/bin/codex --version"] = PluginCommandOutcome(end: .timedOut)

        guard case .unknown(let reason) = CodexPluginSteps.findFace(in: fake.world()) else {
            return XCTFail("a codex that hangs is not a missing one")
        }

        XCTAssertTrue(reason.contains("/opt/homebrew/bin/codex: timed out"), reason)
        XCTAssertEqual(fake.commands.filter { $0.hasPrefix("/opt/homebrew/bin/codex") },
                       ["/opt/homebrew/bin/codex --version"])
        guard case .refused(let refusal, _) = CodexPluginSteps.getPreparation(.install, own: "1.0.0", in: fake.world())
        else { return XCTFail("nothing can be installed through a codex that hangs") }
        XCTAssertEqual(refusal, reason)
        XCTAssertEqual(fake.changingRuns, [])
    }

    func testACodexThatExitedWithAnErrorIsTheFallbackBeforeOneThatHung() {
        let fake = FakePluginWorld()
        fake.executables = ["/opt/homebrew/bin/codex", "/usr/local/bin/codex"]
        fake.answers["/opt/homebrew/bin/codex --version"] = PluginCommandOutcome(end: .timedOut)
        fake.answers["/usr/local/bin/codex --version"] = FakePluginWorld.printed("", code: 1)

        let target = CodexPluginTargets.find(in: fake.world())
        _ = CodexPluginSteps.findFace(in: fake.world())

        XCTAssertEqual(target?.cli, "/usr/local/bin/codex")
        XCTAssertNil(target?.trouble)
        XCTAssertTrue(fake.commands.contains(
            FakePluginWorld.key("/usr/local/bin/codex", CodexPluginSteps.listArguments)
        ), "an exit with an error may be about --version alone, so the list is still asked")
    }

    func testACodexAnotherUserCanChangeIsNeverStarted() {
        let fake = FakePluginWorld()
        fake.addCodex("/opt/homebrew/bin/codex")
        fake.ownerTroubles["/opt/homebrew/bin/codex"] = "every user can change it"
        fake.answers[shellKey] = FakePluginWorld.printed("\n__HATS_PATH__/opt/homebrew/bin")
        var lines: [[String: String]] = []
        let notes = SkippedCopyNotes(operation: "codexCopy.skipped") { _, details in lines.append(details) }

        XCTAssertNil(CodexPluginTargets.find(in: fake.world(), notes: notes))
        XCTAssertFalse(fake.commands.contains("/opt/homebrew/bin/codex --version"))
        XCTAssertEqual(lines, [["path": "/opt/homebrew/bin/codex", "reason": "every user can change it"]])

        fake.addCodex("/usr/local/bin/codex")
        XCTAssertEqual(CodexPluginTargets.find(in: fake.world(), notes: notes)?.cli, "/usr/local/bin/codex")
    }

    func testWhenNoCodexAnswersTheFirstIsKeptSoTheRowCanSayWhy() {
        let fake = FakePluginWorld()
        fake.executables = ["/opt/homebrew/bin/codex"]

        XCTAssertEqual(CodexPluginTargets.find(in: fake.world())?.cli, "/opt/homebrew/bin/codex")
        guard case .unknown(let reason) = CodexPluginSteps.findFace(in: fake.world()) else {
            return XCTFail("a codex that is there but does not start is not a missing one")
        }
        XCTAssertTrue(reason.contains("could not start"), reason)
    }

    func testTheKnownFoldersAreLookedAtInOrder() {
        let fake = FakePluginWorld()
        fake.addCodex("/opt/homebrew/bin/codex")
        fake.addCodex("/Users/someone/.local/bin/codex")

        XCTAssertEqual(CodexPluginTargets.find(in: fake.world())?.cli, "/opt/homebrew/bin/codex")
        XCTAssertEqual(CodexPluginTargets.getKnownFolders(home: "/h"), [
            "/opt/homebrew/bin",
            "/usr/local/bin",
            "/h/.local/bin",
        ])
    }

    func testOtherwiseThePathOfALoginShellIsSearched() {
        let fake = FakePluginWorld()
        fake.addCodex("/Users/someone/.nvm/versions/node/v22/bin/codex")
        fake.answers[shellKey] = FakePluginWorld.printed("\n__HATS_PATH__/Users/someone/.nvm/versions/node/v22/bin:/usr/bin")

        let target = CodexPluginTargets.find(in: fake.world())

        XCTAssertEqual(target?.cli, "/Users/someone/.nvm/versions/node/v22/bin/codex")
        XCTAssertEqual(target?.environment["PATH"], "/Users/someone/.nvm/versions/node/v22/bin:/usr/bin",
                       "the codex folder is already on the PATH, so it is not added twice")
    }

    func testTextAProfilePrintsBeforeThePathIsSkipped() {
        let printed = "Welcome!\n__HATS_PATH__ said by a profile\n__HATS_PATH__/opt/bin:/usr/bin\n"

        XCTAssertEqual(CodexPluginTargets.getPath(fromShellOutput: printed), "/opt/bin:/usr/bin")
        XCTAssertNil(CodexPluginTargets.getPath(fromShellOutput: "/opt/bin:/usr/bin\n"), "no marker, no path")
    }

    func testAFishPathJoinedWithSpacesIsSplitOnSpaces() {
        let printed = "\n__HATS_PATH__/Users/someone/.local/bin /opt/homebrew/bin /usr/bin"

        XCTAssertEqual(
            CodexPluginTargets.getPath(fromShellOutput: printed),
            "/Users/someone/.local/bin:/opt/homebrew/bin:/usr/bin"
        )
        XCTAssertEqual(CodexPluginTargets.printPath, "printf '\\n__HATS_PATH__%s' \"$PATH\"")
    }

    func testTheCodexFolderGoesFirstWhenThePathLacksIt() {
        let fake = FakePluginWorld()

        let target = CodexPluginTargets.createTarget(cli: "/a/codex", path: "/usr/bin:/bin", world: fake.world())

        XCTAssertEqual(target.environment["PATH"], "/a:/usr/bin:/bin")
    }

    func testNoCodexAnywhereIsNoTarget() {
        let fake = FakePluginWorld()
        fake.answers[shellKey] = FakePluginWorld.printed("\n__HATS_PATH__/usr/bin:/bin")

        XCTAssertNil(CodexPluginTargets.find(in: fake.world()))
        XCTAssertEqual(CodexPluginSteps.findFace(in: fake.world()), .noCodex)
        XCTAssertEqual(fake.changingRuns, [])
    }

    func testAFailingShellIsNoTarget() {
        let fake = FakePluginWorld()
        fake.answers[shellKey] = PluginCommandOutcome(end: .timedOut)

        XCTAssertNil(CodexPluginTargets.find(in: fake.world()))
    }

    func testTheCodexHomeFollowsTheStateFolderOverride() {
        let fake = FakePluginWorld()
        fake.executables = ["/opt/homebrew/bin/codex"]
        fake.environment[StateDirectory.overrideName] = "/tmp/state"

        XCTAssertEqual(CodexPluginTargets.find(in: fake.world())?.environment["CODEX_HOME"], "/tmp/state/codex")

        fake.environment["CODEX_HOME"] = "/elsewhere/codex"
        XCTAssertEqual(CodexPluginTargets.find(in: fake.world())?.codexHome, "/elsewhere/codex")
    }

    func testAfterQuitNoCodexCommandStarts() {
        let fake = FakePluginWorld.withCodex()
        let center = NotificationCenter()
        let work = SessionHandoffWork(world: fake.world(), center: center)

        center.post(name: NSApplication.willTerminateNotification, object: nil)
        let face = CodexPluginSteps.findFace(in: work.world)

        XCTAssertEqual(fake.runs, [], "after Quit not one codex command reaches the system")
        guard case .unknown(let reason) = face else { return XCTFail("\(face)") }
        XCTAssertTrue(reason.contains("Hats is quitting"))
    }
}
