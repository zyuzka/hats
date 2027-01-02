import XCTest
@testable import Hats

final class SessionParseTests: XCTestCase {
    private let spacedPath = "/Users/Build User/bin/claude"

    private func executables(_ pairs: [Int32: String]) -> [Int32: String] { pairs }

    func testAnExecutablePathIsTheWholeRestOfTheLine() {
        let map = Session.parsedExecutables(psOutput: """
        1234 claude
        77 /opt/homebrew/bin/claude
        88 \(spacedPath)
        99
        """)
        XCTAssertEqual(map[1234], "claude")
        XCTAssertEqual(map[77], "/opt/homebrew/bin/claude")
        XCTAssertEqual(map[88], spacedPath)
        XCTAssertNil(map[99])
    }

    func testABareClaudeIsAnInteractiveSession() {
        let session = Session.parse(psLine: "1234 05:12 claude",
                                    executables: executables([1234: "claude"]))
        XCTAssertEqual(session?.pid, 1234)
        XCTAssertEqual(session?.elapsed, "05:12")
        XCTAssertEqual(session?.isInteractive, true)
    }

    func testAClaudeReachedByAbsolutePathIsTheSameSession() {
        let session = Session.parse(psLine: "77 1-02:03:04 /opt/homebrew/bin/claude --continue",
                                    executables: executables([77: "/opt/homebrew/bin/claude"]))
        XCTAssertEqual(session?.pid, 77)
        XCTAssertEqual(session?.isInteractive, true)
    }

    func testAClaudeUnderAPathWithASpaceIsStillASession() {
        let session = Session.parse(psLine: "88 00:07 \(spacedPath) --continue",
                                    executables: executables([88: spacedPath]))
        XCTAssertEqual(session?.pid, 88)
        XCTAssertEqual(session?.isInteractive, true)
    }

    func testAHelperProcessWithClaudeInItsPathIsNotASession() {
        let map = executables([88: "/Users/x/.claude/bin/mcp-server",
                               89: "/opt/homebrew/bin/node"])
        XCTAssertNil(Session.parse(psLine: "88 00:01 /Users/x/.claude/bin/mcp-server",
                                   executables: map))
        XCTAssertNil(Session.parse(psLine: "89 00:01 node /Users/x/claude-agent-server/index.js",
                                   executables: map))
    }

    func testAProcessWithNoExecutableRecordedIsNotASession() {
        XCTAssertNil(Session.parse(psLine: "1234 05:12 claude", executables: [:]))
    }

    func testAOneShotInvocationIsNotInteractive() {
        let map = executables([5: "claude"])
        XCTAssertEqual(Session.parse(psLine: "5 00:02 claude -p 'ask'",
                                     executables: map)?.isInteractive, false)
        XCTAssertEqual(Session.parse(psLine: "5 00:02 claude -p",
                                     executables: map)?.isInteractive, false)
        XCTAssertEqual(Session.parse(psLine: "5 00:02 claude --print hello",
                                     executables: map)?.isInteractive, false)
    }

    func testDiscoveryKeepsABatchSessionBecauseItHoldsThePortJustTheSame() {
        let table: ([String]) -> String? = { arguments in
            arguments.contains("pid=,comm=")
                ? "111 /usr/local/bin/claude\n222 /usr/local/bin/claude\n333 /bin/zsh\n"
                : "111 01:00 claude\n222 00:20 claude -p ask\n333 09:00 zsh\n"
        }
        let found = SessionDiscovery.everySessionThatHoldsAPort(readingTheProcessTable: table)
        XCTAssertEqual(found?.map(\.pid), [111, 222],
                       "the reader answers a dependency question, and a claude -p run loses the "
                           + "gateway exactly as an interactive one does; zsh is not a session")
        XCTAssertEqual(found?.map(\.isInteractive), [true, false],
                       "the flag is still carried, because the display filter is applied where the "
                           + "display is")
    }

    private func findServiceCommands(_ arguments: [[String]?]) -> [Int32]? {
        let rows = arguments.enumerated().map { ($0.offset + 1, ($0.element ?? ["claude", "plugin", "test"])) }
        let table: ([String]) -> String? = { asked in
            rows.map { pid, words in
                asked.contains("pid=,comm=")
                    ? "\(pid) /usr/local/bin/claude"
                    : "\(pid) 00:20 " + words.joined(separator: " ")
            }.joined(separator: "\n")
        }

        let sessions = SessionDiscovery.everySessionThatHoldsAPort(
            readingTheProcessTable: table,
            readingTheEnvironment: { _, _ in .read([:]) },
            readingTheArguments: { arguments[Int($0) - 1] }
        )
        XCTAssertEqual(sessions?.count, arguments.count, "the list keeps every process")

        return sessions?.filter(\.isServiceCommand).map(\.pid)
    }

    func testACommandThatHoldsNoConversationIsMarked() {
        XCTAssertEqual(findServiceCommands([
            ["claude", "plugin", "test", "plugin"],
            ["claude", "plugins", "list"],
            ["claude", "doctor"],
            ["claude", "install", "stable"],
            ["claude", "update"],
            ["claude", "upgrade"],
        ]), [1, 2, 3, 4, 5, 6])
    }

    func testWhatMayHoldAConversationIsNotMarked() {
        XCTAssertEqual(findServiceCommands([
            ["claude", "plugin test fails, fix it"],
            ["claude", "-p", "plugin"],
            ["claude", "--continue", "install"],
            ["claude", "plugin", "eval"],
            ["claude", "mcp", "serve"],
            ["claude", "update", "-p"],
            ["claude", "plugin", "--print"],
            nil,
        ]), [], "an unreadable process counts as a session")
    }

    func testDiscoveryReportsNothingRatherThanAnEmptyListWhenPsFails() {
        XCTAssertNil(SessionDiscovery.everySessionThatHoldsAPort(readingTheProcessTable: { _ in nil }),
                     "nil is unknown and the guard refuses on it; an empty list would read as safe")
    }

    func testALineThatIsNotAProcessRowIsNotASession() {
        let map = executables([1234: "claude"])
        XCTAssertNil(Session.parse(psLine: "", executables: map))
        XCTAssertNil(Session.parse(psLine: "PID ELAPSED COMMAND", executables: map))
        XCTAssertNil(Session.parse(psLine: "1234 05:12", executables: map))
    }
}
