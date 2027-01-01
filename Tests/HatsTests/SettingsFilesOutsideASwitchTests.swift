import XCTest
@testable import Hats

final class SettingsFilesOutsideASwitchTests: OffMainCase {
    private struct Refused: Error {}

    private struct FileOnDisk: Equatable {
        let data: Data
        let permissions: Int
    }

    private let settings = [
        ".claude/settings.json": #"{"permissions":{"deny":["Read(./.env)"]},"sandbox":{"enabled":true}}"#,
        ".claude/settings.local.json": #"{"permissions":{"allow":["Bash(ls:*)"]},"enabledMcpjsonServers":["one"]}"#,
        ".claude/CLAUDE.md": "never push to develop\n",
        ".claude/hooks/guard.sh": "#!/bin/sh\nexit 2\n",
        ".claude/projects/-p-one/memory/MEMORY.md": "- a fact\n",
        ".claude/skills/one/SKILL.md": "---\nname: one\n---\n",
        "p/one/.mcp.json": #"{"mcpServers":{"one":{"command":"one"}}}"#,
        "p/one/.claude/settings.json": #"{"hooks":{"PreToolUse":[]}}"#,
        "p/one/CLAUDE.md": "rules of the project\n",
    ]

    private func write() throws {
        for (place, text) in settings {
            let file = home.appendingPathComponent(place)
            try FileManager.default.createDirectory(
                at: file.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            try Data(text.utf8).write(to: file)
            try FileManager.default.setAttributes(
                [.posixPermissions: place.hasSuffix(".sh") ? 0o755 : 0o644],
                ofItemAtPath: file.path
            )
        }
    }

    private func readEverythingElse() throws -> [String: FileOnDisk] {
        let names = try FileManager.default.subpathsOfDirectory(atPath: home.path)
        var found: [String: FileOnDisk] = [:]
        for name in names where ![".claude.json", "accounts.json"].contains(name) {
            let path = home.appendingPathComponent(name).path
            let facts = try FileManager.default.attributesOfItem(atPath: path)
            guard facts[.type] as? FileAttributeType == .typeRegular else { continue }
            found[name] = FileOnDisk(
                data: try Data(contentsOf: URL(fileURLWithPath: path)),
                permissions: (facts[.posixPermissions] as? Int) ?? -1
            )
        }

        return found
    }

    private func assertOnlyTheAccountFileChanged(
        since before: [String: FileOnDisk],
        wearing worn: Account,
        after step: String
    ) throws {
        XCTAssertEqual(CLIState.readIdentity(at: stateFile)?.email, worn.email, "\(step): .claude.json")
        let now = try readEverythingElse()
        XCTAssertEqual(now.keys.sorted(), before.keys.sorted(), "\(step): a file appeared or is gone")
        for (name, file) in before { XCTAssertEqual(now[name], file, "\(step): \(name) is not as it was") }
    }

    func testSwitchesAFailedOneAndARestartChangeNoSettingsFileButTheAccountFile() throws {
        try write()
        let before = try readEverythingElse()
        XCTAssertEqual(before.count, settings.count)

        for hat in [b, a].compactMap({ $0 }) {
            let putting = putOn(hat)
            finish(putting)
            XCTAssertTrue(try XCTUnwrap(putting.done).get())
            try assertOnlyTheAccountFileChanged(since: before, wearing: hat, after: "a switch to \(hat.email)")
        }

        let writing = store.writingIdentity
        store.writingIdentity = { _, _ in throw Refused() }
        let failing = putOn(b)
        finish(failing)
        XCTAssertThrowsError(try XCTUnwrap(failing.done).get()) { XCTAssertTrue($0 is Refused, "\($0)") }
        store.writingIdentity = writing
        try assertOnlyTheAccountFileChanged(since: before, wearing: a, after: "a switch that failed")

        forgetTheSessions()
        store = createStore()
        desk = createDesk()
        desk.syncWithTheCurrentConfiguration(reportingErrors: true)
        try assertOnlyTheAccountFileChanged(since: before, wearing: a, after: "a restart")
        let putting = putOn(c)
        finish(putting)
        XCTAssertTrue(try XCTUnwrap(putting.done).get())
        try assertOnlyTheAccountFileChanged(since: before, wearing: c, after: "a switch after the restart")
    }
}
