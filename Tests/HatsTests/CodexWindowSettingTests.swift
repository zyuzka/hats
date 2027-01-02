import XCTest
@testable import Hats

final class CodexWindowSettingTests: XCTestCase {
    private func decode(_ json: String) throws -> AppSettings {
        try JSONDecoder().decode(AppSettings.self, from: Data(json.utf8))
    }

    private func model() -> (HatsModel, RecordingActions) {
        let model = HatsModel()
        let actions = RecordingActions(model: model, isPortMoved: true)
        model.actions = actions

        return (model, actions)
    }

    func testAFileFromBeforeTheFieldReadsAsOneMillion() throws {
        let old = try decode(#"{"gatewayPort": 9001}"#)

        XCTAssertEqual(old.codexContextWindow, 1_000_000)
        XCTAssertEqual(old.gatewayPort, 9001)
    }

    func testAWindowOutsideTheRangeOrBrokenReadsAsTheDefault() throws {
        XCTAssertEqual(try decode(#"{"codexContextWindow": 99999}"#).codexContextWindow, 1_000_000)
        XCTAssertEqual(try decode(#"{"codexContextWindow": 10000001}"#).codexContextWindow, 1_000_000)
        XCTAssertEqual(try decode(#"{"codexContextWindow": "big"}"#).codexContextWindow, 1_000_000)
        XCTAssertEqual(try decode(#"{"codexContextWindow": 100000}"#).codexContextWindow, 100_000)
        XCTAssertEqual(try decode(#"{"codexContextWindow": 10000000}"#).codexContextWindow, 10_000_000)
    }

    func testTheWindowSurvivesAnEncodeAndADecode() throws {
        var settings = AppSettings()
        settings.codexContextWindow = 400_000
        let data = try JSONEncoder().encode(settings)

        XCTAssertEqual(try JSONDecoder().decode(AppSettings.self, from: data).codexContextWindow, 400_000)
    }

    func testEnterAppliesTheWindow() {
        let (model, actions) = model()
        let drafts = SettingsDrafts()
        drafts.setText(
            "400000",
            of: .codexWindow,
            in: model.snapshot.settings
        )

        drafts.apply(.codexWindow, model)

        XCTAssertEqual(actions.calls, [
            "codexWindow 400000",
        ])
        XCTAssertEqual(model.snapshot.settings.codexContextWindow, 400_000)
        XCTAssertEqual(drafts.drafts, [:])
    }

    func testAWindowOutsideTheRangeIsNotApplied() {
        let (model, actions) = model()
        let drafts = SettingsDrafts()
        let stored = model.snapshot.settings

        drafts.setText(
            "99999",
            of: .codexWindow,
            in: stored
        )
        drafts.apply(.codexWindow, model)
        let below = drafts.getState(.codexWindow, in: stored)
        drafts.setText(
            "10000001",
            of: .codexWindow,
            in: stored
        )
        let above = drafts.getState(.codexWindow, in: stored)

        XCTAssertEqual(actions.calls, [])
        XCTAssertEqual(below.reason, "from 100000 to 10000000 tokens")
        XCTAssertTrue(below.isRefusedDraft)
        XCTAssertTrue(above.isRefusedDraft)
        XCTAssertNil(drafts.getChanges(.codexWindow, in: stored))
        XCTAssertEqual(drafts.getLeftovers(in: stored).map(\.name), [
            "Codex window",
        ])
    }

    func testTheNoteNamesTheSavePercent() {
        XCTAssertTrue(HatsCopy.getCodexWindowNote(savePercent: 90, window: 1_000_000).hasPrefix(
            "Codex compacts after a turn at 90% of the running model's usable window."
        ))
    }

    func testTheNoteOfASmallWindowSaysHatsWritesNoPercentLine() {
        let note = HatsCopy.getCodexWindowNote(savePercent: 11, window: 100_000)

        XCTAssertTrue(note.hasPrefix(
            "With this window and “Save a resume note at 11%”, the save point is 10450 tokens, not above 40000, "
                + "so Hats writes no percent line. Codex compacts at its own limit, 90% of the running model's window."
        ))
        XCTAssertFalse(note.contains("compacts after a turn at 11%"))
    }
}
