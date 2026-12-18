import XCTest
@testable import Hats

final class CodexWindowWiringTests: XCTestCase {
    private func sourceOf(_ name: String) -> String {
        let source = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Sources/Hats/\(name)")

        return (try? String(contentsOf: source, encoding: .utf8)) ?? ""
    }

    private func getBody(of function: String, in source: String) throws -> Substring {
        let start = try XCTUnwrap(source.range(of: function), "\(function) is gone")
        let rest = source[start.upperBound...]
        let end = rest.range(of: "\n    }\n")?.lowerBound ?? rest.endIndex

        return rest[..<end]
    }

    func testTheSyncGetsTheWindowFromTheSettings() throws {
        let source = sourceOf("AppDelegate+ContextThresholds.swift")

        let sync = try getBody(of: "func syncTheCodexWindow() {", in: source)

        XCTAssertTrue(sync.contains("codexCompact.sync(\n            savePercent: settings.contextThresholds.savePercent,\n"
                                        + "            window: settings.codexContextWindow\n        )"),
                      "the window written to config.toml is the one in the settings")
    }

    func testANewWindowIsSavedAndSyncedAtOnce() throws {
        let source = sourceOf("AppDelegate+ContextThresholds.swift")

        let apply = try getBody(of: "func applyCodexWindow(_ window: Int) {", in: source)

        XCTAssertTrue(apply.contains("settings.codexContextWindow = window"))
        XCTAssertTrue(apply.contains("saveSettings()"), "without it the window is lost at the next start")
        XCTAssertTrue(apply.contains("syncTheCodexWindow()"), "without it the line waits for the next redraw")
    }

    func testTheRedrawCopiesTheProjectOverridesIntoTheSnapshotBeforeShowingIt() throws {
        let redraw = try getBody(of: "func redraw() {", in: sourceOf("AppDelegate+Redraw.swift"))

        let copy = try XCTUnwrap(
            redraw.range(of: "snapshot.codexWindowOverrides = codexCompact.overrides"),
            "without it the warning under the Codex window field never shows"
        )
        let show = try XCTUnwrap(redraw.range(of: "popover.model.snapshot = snapshot"))
        XCTAssertLessThan(
            copy.lowerBound,
            show.lowerBound,
            "a copy after the snapshot is shown reaches nobody"
        )
    }
}
