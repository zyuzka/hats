import XCTest
@testable import Hats

final class ContextPluginRowsTests: XCTestCase {
    private func source(_ path: String) throws -> String {
        let url = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent(path)

        return try String(contentsOf: url, encoding: .utf8)
    }

    func testThePluginRowsOpenTheContextTabAndAreGoneFromGeneral() throws {
        let general = try source("Sources/Hats/GeneralPanel.swift")
        let context = try source("Sources/Hats/ContextThresholdsPanel.swift")

        XCTAssertFalse(general.contains("SessionHandoffRowView("), "the Session handoff row left General")
        XCTAssertFalse(general.contains("CodexPluginRowView("), "the Codex plugin row left General")
        XCTAssertTrue(
            context.contains("        VStack(alignment: .leading, spacing: 10) {\n            ContextPluginRows(model: model)\n"),
            "the plugin rows come first on the Context (beta) tab"
        )
    }

    func testTheSettingsWindowOpensOnGeneralUntilATabIsAskedFor() {
        XCTAssertEqual(SettingsTabChoice().tab, .general)
    }
}
