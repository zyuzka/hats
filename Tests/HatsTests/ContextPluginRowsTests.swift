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
            context.contains("        ScrollView {\n            ContextPluginRows(model: model).padding(.top, 14)\n            content\n"),
            "the plugin rows come first on the Context (beta) tab, outside the padding of the thresholds"
        )
    }

    func testANewSettingsWindowOpensOnGeneralUnlessATabIsAskedFor() {
        XCTAssertEqual(
            SettingsTabChoice.getTabOnOpening(
                asked: nil,
                shown: .context,
                isTheWindowOpen: false
            ),
            .general,
            "the gear after a plugin notification opens General again"
        )
        XCTAssertEqual(
            SettingsTabChoice.getTabOnOpening(
                asked: .context,
                shown: .general,
                isTheWindowOpen: false
            ),
            .context
        )
    }

    func testAnOpenSettingsWindowKeepsItsTabUnlessATabIsAskedFor() {
        XCTAssertEqual(
            SettingsTabChoice.getTabOnOpening(
                asked: nil,
                shown: .gateway,
                isTheWindowOpen: true
            ),
            .gateway
        )
        XCTAssertEqual(
            SettingsTabChoice.getTabOnOpening(
                asked: .context,
                shown: .gateway,
                isTheWindowOpen: true
            ),
            .context
        )
    }
}
