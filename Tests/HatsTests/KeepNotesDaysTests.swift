import XCTest
@testable import Hats

final class KeepNotesDaysTests: XCTestCase {
    private struct Table: Decodable {
        struct Case: Decodable {
            let name: String
            let text: String?
            let written: Int?
        }

        let key: String
        let min: Int
        let max: Int
        let `default`: Int
        let settings: [Case]
    }

    private var root: URL!
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("keep-notes-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: root)
    }

    private func readTable() throws -> Table {
        let fixture = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("plugin/tests/fixtures/keep-notes-days.json")

        return try JSONDecoder().decode(Table.self, from: Data(contentsOf: fixture))
    }

    private func getWrittenDays() throws -> Any? {
        let data = try Data(contentsOf: root.appendingPathComponent(WindowThresholdsFile.name))

        return try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])["keep_notes_days"]
    }

    private func model() -> (HatsModel, RecordingActions) {
        let model = HatsModel()
        let actions = RecordingActions(model: model, isPortMoved: true)
        model.actions = actions

        return (model, actions)
    }

    func testEverySettingsFileOfTheSharedTableGivesTheTermHatsWrites() throws {
        let table = try readTable()
        XCTAssertEqual(table.key, "keep_notes_days")
        XCTAssertEqual(table.min...table.max, ContextThresholds.keepNotesRange)
        XCTAssertEqual(table.default, ContextThresholds.defaultKeepNotesDays)
        XCTAssertGreaterThanOrEqual(table.settings.count, 13)
        for entry in table.settings {
            let url = root.appendingPathComponent("settings.json")
            try? FileManager.default.removeItem(at: url)
            try entry.text.map { try Data($0.utf8).write(to: url) }
            var file = WindowThresholdsFile(root: root)

            let loaded = AppSettings.loaded(from: url)
            _ = file.setThresholds(loaded.contextThresholds, limits: loaded.limitThresholds, at: now)

            let days = try XCTUnwrap(try getWrittenDays(), "the key is always there: \(entry.name)")
            XCTAssertEqual(days as? Int, entry.written, entry.name)
            XCTAssertEqual(days is NSNull, entry.written == nil, entry.name)
        }
    }

    func testASettingsFileThatCannotBeReadKeepsEveryNote() throws {
        let folder = root.appendingPathComponent("settings.json")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)

        XCTAssertNil(AppSettings.loaded(from: folder).contextThresholds.keepNotesDays)
    }

    func testTheTermAndTheSwitchSurviveARestart() throws {
        let url = root.appendingPathComponent("settings.json")
        for days in [7, 365, nil] {
            var settings = AppSettings()
            settings.contextThresholds.keepNotesDays = days
            try settings.save(to: url)

            XCTAssertEqual(AppSettings.loaded(from: url).contextThresholds.keepNotesDays, days)
        }
    }

    func testTheSwitchTurnsTheRemovalOffAndGivesTheLastNumberBack() {
        var thresholds = ContextThresholds()
        thresholds.keepNotesDays = 45

        thresholds.setKeepNotes(isRemoving: false)
        thresholds.setKeepNotes(isRemoving: false)
        XCTAssertNil(thresholds.keepNotesDays)
        thresholds.setKeepNotes(isRemoving: true)
        thresholds.setKeepNotes(isRemoving: true)
        XCTAssertEqual(thresholds.keepNotesDays, 45)

        thresholds = .keepingEveryNote
        thresholds.setKeepNotes(isRemoving: true)
        XCTAssertEqual(thresholds.keepNotesDays, 90, "no number was there before")
    }

    func testTheLastNumberSurvivesARestartAndABadOneCountsAsNone() throws {
        let url = root.appendingPathComponent("settings.json")
        var settings = AppSettings()
        settings.contextThresholds.keepNotesDays = 365
        settings.contextThresholds.setKeepNotes(isRemoving: false)
        try settings.save(to: url)
        var loaded = AppSettings.loaded(from: url).contextThresholds
        XCTAssertNil(loaded.keepNotesDays)
        loaded.setKeepNotes(isRemoving: true)
        XCTAssertEqual(loaded.keepNotesDays, 365)

        for bad in ["6", "366", "\"45\"", "null"] {
            let text = "{\"contextThresholds\": {\"keepNotesDays\": null, \"lastKeepNotesDays\": \(bad)}}"
            try Data(text.utf8).write(to: url)
            var thresholds = AppSettings.loaded(from: url).contextThresholds
            XCTAssertNil(thresholds.keepNotesDays, bad)
            thresholds.setKeepNotes(isRemoving: true)
            XCTAssertEqual(thresholds.keepNotesDays, 90, bad)
        }
    }

    func testEnterAppliesTheTermAndNothingElse() {
        let (model, actions) = model()
        let drafts = SettingsDrafts()
        let before = model.snapshot.settings.contextThresholds
        drafts.setText("365", of: .keepNotes, in: model.snapshot.settings)

        drafts.apply(.keepNotes, model)

        var expected = before
        expected.keepNotesDays = 365
        XCTAssertEqual(actions.calls.count, 1)
        XCTAssertEqual(model.snapshot.settings.contextThresholds, expected)
        XCTAssertEqual(drafts.drafts, [:])
    }

    func testATermOutsideTheRangeIsNotAppliedAndTheReasonIsShown() {
        for text in ["6", "366", "0"] {
            let (model, actions) = model()
            let drafts = SettingsDrafts()
            drafts.setText(text, of: .keepNotes, in: model.snapshot.settings)

            drafts.apply(.keepNotes, model)

            let state = drafts.getState(.keepNotes, in: model.snapshot.settings)
            XCTAssertEqual(actions.calls, [], text)
            XCTAssertEqual(state.reason, "from 7 to 365 days", text)
            XCTAssertTrue(state.isRefusedDraft, text)
            XCTAssertEqual(drafts.getLeftovers(in: model.snapshot.settings).map(\.name), ["Keep resume notes"], text)
        }
    }

    func testATermThatWasNotWrittenIsToldUntilAWriteSucceeds() throws {
        let channel = ContextThresholdsChannel(root: root, launchedAt: now, notify: { _ in }, log: { _, _ in })
        var thresholds = ContextThresholds()
        thresholds.keepNotesDays = 30
        channel.setThresholds(thresholds, limits: LimitThresholds(), at: now)
        XCTAssertNil(channel.notWritten)
        let file = root.appendingPathComponent(WindowThresholdsFile.name)
        try FileManager.default.removeItem(at: file)
        try FileManager.default.createDirectory(at: file, withIntermediateDirectories: true)

        thresholds.keepNotesDays = 365
        channel.setThresholds(thresholds, limits: LimitThresholds(), at: now)
        XCTAssertNotNil(channel.notWritten)
        channel.setThresholds(thresholds, limits: LimitThresholds(), at: now)
        XCTAssertNotNil(channel.notWritten, "every redraw tries again and says so again")
        thresholds.keepNotesDays = 30
        channel.setThresholds(thresholds, limits: LimitThresholds(), at: now)
        XCTAssertNotNil(channel.notWritten, "going back to the value written first is a write too")

        try FileManager.default.removeItem(at: file)
        channel.setThresholds(thresholds, limits: LimitThresholds(), at: now)
        XCTAssertNil(channel.notWritten)
        XCTAssertEqual(try getWrittenDays() as? Int, 30)
    }

    func testABrokenStageFolderIsNotAFailureOfTheTerm() throws {
        try Data("x".utf8).write(to: root.appendingPathComponent(WindowThresholdsFile.stageFolderName))
        let channel = ContextThresholdsChannel(root: root, launchedAt: now, notify: { _ in }, log: { _, _ in })

        channel.setThresholds(ContextThresholds(), limits: LimitThresholds(), at: now)

        XCTAssertNil(channel.notWritten)
        XCTAssertEqual(try getWrittenDays() as? Int, 90)
    }

    func testTheSwitchIsOnExactlyWithoutATermAndTurnsItOffAndOn() {
        let (model, actions) = model()
        let neverRemove = KeepNotesRow.getNeverRemove(model)
        model.snapshot.settings.contextThresholds.keepNotesDays = 45
        XCTAssertFalse(neverRemove.wrappedValue)

        neverRemove.wrappedValue = true
        XCTAssertNil(model.snapshot.settings.contextThresholds.keepNotesDays)
        XCTAssertTrue(neverRemove.wrappedValue)

        neverRemove.wrappedValue = false
        XCTAssertEqual(model.snapshot.settings.contextThresholds.keepNotesDays, 45)
        XCTAssertFalse(neverRemove.wrappedValue)
        XCTAssertEqual(actions.calls.count, 2)
    }

    func testSettingsThatWereNotSavedAreToldInTheRow() throws {
        let url = root.appendingPathComponent("settings.json")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        let reason = try XCTUnwrap(AppSettings().findTroubleSaving(to: url))
        try FileManager.default.removeItem(at: url)
        XCTAssertNil(AppSettings().findTroubleSaving(to: url))

        var snapshot = HatsSnapshot(autoSwitchWarning: nil)
        XCTAssertEqual(HatsCopy.getKeepNotesFailures(snapshot), [])
        snapshot.settingsNotSaved = reason
        XCTAssertEqual(HatsCopy.getKeepNotesFailures(snapshot).count, 1)
        XCTAssertTrue(HatsCopy.getKeepNotesFailures(snapshot)[0].contains(reason))
        XCTAssertTrue(HatsCopy.getKeepNotesFailures(snapshot)[0].contains("may come back"))
        snapshot.thresholdsNotWritten = "disk full"
        XCTAssertEqual(HatsCopy.getKeepNotesFailures(snapshot).count, 2)
        XCTAssertTrue(HatsCopy.getKeepNotesFailures(snapshot)[0].contains("disk full"))

        let source = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Sources/Hats/AppDelegate+Redraw.swift")
        let redraw = try String(contentsOf: source, encoding: .utf8)
        XCTAssertTrue(redraw.contains("        snapshot.settingsNotSaved = settingsNotSaved\n"))
        XCTAssertTrue(redraw.contains("        settingsNotSaved = settings.findTroubleSaving()\n"))
    }

    func testTheTextsSayWhichNotesStayAndWhatHappensWithoutAValue() {
        let note = HatsCopy.getKeepNotesNote(days: 90)
        XCTAssertTrue(note.contains("Claude notes that stay: one never saved"))
        XCTAssertTrue(note.contains("made before Hats could remove them"))
        XCTAssertTrue(note.contains("Codex notes go by age alone, except the note of the current session"))
        var snapshot = HatsSnapshot(autoSwitchWarning: nil)
        snapshot.thresholdsNotWritten = "disk full"
        XCTAssertTrue(HatsCopy.getKeepNotesFailures(snapshot)[0].contains(
            "without one, Claude notes are not removed and Codex notes are removed after 30 days"
        ))
    }

    func testTheRowShowsTheFailureAndSaysWhatMacOSMayDo() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let read = { (name: String) in
            try String(contentsOf: root.appendingPathComponent("Sources/Hats/\(name).swift"), encoding: .utf8)
        }
        let row = try read("KeepNotesRow")

        XCTAssertTrue(row.contains("ForEach(HatsCopy.getKeepNotesFailures(model.snapshot), id: \\.self) { warning($0) }"))
        XCTAssertTrue(row.contains("isOn: Self.getNeverRemove(model))"))
        XCTAssertTrue(row.contains("if let reason = state.reason { warning(reason) }"))
        XCTAssertTrue(try read("ContextThresholdsPanel").contains("KeepNotesRow(model: model, drafts: drafts)"))
        for days in [nil, 90] {
            XCTAssertTrue(HatsCopy.getKeepNotesNote(days: days).contains("macOS may delete them earlier"))
        }
    }
}
