import XCTest
@testable import Hats

final class CodexCompactLimitSyncTests: XCTestCase {
    private let folder = FileManager.default.temporaryDirectory
        .appendingPathComponent("hats-codex-compact-sync-\(UUID().uuidString.prefix(8))")
    private var lines: [(String, [String: String])] = []
    private var clock = Date(timeIntervalSince1970: 1_800_000_000)

    private var config: URL { folder.appendingPathComponent("codex/config.toml") }

    private let window = "model_context_window = 1000000 # set by Hats\n"
    private let percent90 = "model_post_turn_compact_threshold_percent = 90 # set by Hats\n"

    override func setUpWithError() throws {
        try FileManager.default.createDirectory(at: config.deletingLastPathComponent(), withIntermediateDirectories: true)
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: folder)
    }

    private func makeSync() -> CodexCompactLimitSync {
        CodexCompactLimitSync(
            config: config,
            log: { [weak self] name, details in self?.lines.append((name, details)) },
            now: { [unowned self] in clock },
            whenOverridesChange: {}
        )
    }

    private func read() -> String? { try? String(contentsOf: config, encoding: .utf8) }

    private func write(_ text: String) throws {
        try text.write(
            to: config,
            atomically: true,
            encoding: .utf8
        )
    }

    private func writeNotText() throws {
        let bytes: [UInt8] = [
            0xFF,
            0xFE,
        ]
        try Data(bytes).write(to: config)
    }

    private var notTextReason: String {
        CodexError.configWriteFailed(path: config.path, why: "config.toml is not UTF-8 text").localizedDescription
    }

    private func later() { clock = clock.addingTimeInterval(CodexCompactLimitSync.lookEvery) }

    private var names: [String] { lines.map(\.0) }

    func testAFileWithoutOurLinesGetsBothAndOneWrittenLine() throws {
        try write("model = \"gpt\"\n")

        makeSync().sync(savePercent: 90, window: 1_000_000)

        XCTAssertEqual(read(), "model = \"gpt\"\n" + window + percent90)
        XCTAssertEqual(names, [
            "codexCompact.written",
        ])
        XCTAssertEqual(lines.first?.1, [
            "window": "1000000",
            "savePercent": "90",
        ])
    }

    func testTodaysFileIsAdoptedWithOneLinePerForeignKey() throws {
        try write("model = \"gpt\"\nmodel_context_window = 1000000\nmodel_auto_compact_token_limit = 950000\n[tui]\nx = 1\n")

        makeSync().sync(savePercent: 90, window: 1_000_000)

        XCTAssertEqual(read(), "model = \"gpt\"\n" + window + percent90 + "[tui]\nx = 1\n")
        XCTAssertEqual(names, [
            "codexCompact.adopted",
            "codexCompact.adopted",
            "codexCompact.written",
        ])
        XCTAssertEqual(lines[0].1, [
            "key": "model_context_window",
            "from": "1000000",
        ])
        XCTAssertEqual(lines[1].1, [
            "key": "model_auto_compact_token_limit",
            "from": "950000",
        ])
    }

    func testOurOldTokenLimitIsRemovedAsAWrite() throws {
        try write("model_auto_compact_token_limit = 232560 # set by Hats\n")

        makeSync().sync(savePercent: 90, window: 1_000_000)

        XCTAssertEqual(read(), window + percent90)
        XCTAssertEqual(names, [
            "codexCompact.written",
        ])
    }

    func testSaveOffRemovesOurLinesAndKeepsTheWindow() throws {
        try write("model = \"gpt\"\n")
        let sync = makeSync()
        sync.sync(savePercent: 90, window: 1_000_000)

        sync.sync(savePercent: nil, window: 1_000_000)

        XCTAssertEqual(read(), "model = \"gpt\"\n" + window)
        XCTAssertEqual(names.last, "codexCompact.removed")
        XCTAssertEqual(lines.last?.1["reason"], "saveOff")
    }

    func testSaveOffLeavesForeignLinesAlone() throws {
        let foreign = "model_post_turn_compact_threshold_percent = 50\nmodel_auto_compact_token_limit = 100000\n"
        try write(foreign + window)

        makeSync().sync(savePercent: nil, window: 1_000_000)

        XCTAssertEqual(read(), foreign + window)
        XCTAssertEqual(names, [])
    }

    func testASmallWindowRemovesOurPercentLineWithTheTokens() throws {
        try write("model = \"gpt\"\n")
        let sync = makeSync()
        sync.sync(savePercent: 11, window: 1_000_000)

        sync.sync(savePercent: 11, window: 100_000)

        XCTAssertEqual(read(), "model = \"gpt\"\nmodel_context_window = 100000 # set by Hats\n")
        XCTAssertEqual(names, [
            "codexCompact.written",
            "codexCompact.removed",
        ])
        XCTAssertEqual(lines.last?.1, [
            "window": "100000",
            "savePercent": "11",
            "reason": "smallWindow",
            "tokens": "10450",
        ])
    }

    func testASmallWindowWithNothingOfOursToRemoveLogsNoRemoval() throws {
        let foreign = "model_post_turn_compact_threshold_percent = 50\n"
        let small = "model_context_window = 100000 # set by Hats\n"
        try write(foreign + small)

        makeSync().sync(savePercent: 11, window: 100_000)

        XCTAssertEqual(read(), foreign + small)
        XCTAssertEqual(names, [])
    }

    func testAnotherWindowIsWrittenAtOnceWithinTenSeconds() throws {
        try write("")
        let sync = makeSync()
        sync.sync(savePercent: 90, window: 1_000_000)

        sync.sync(savePercent: 90, window: 400_000)

        XCTAssertEqual(read(), "model_context_window = 400000 # set by Hats\n" + percent90)
        XCTAssertEqual(names, [
            "codexCompact.written",
            "codexCompact.written",
        ])
        XCTAssertEqual(lines.last?.1["window"], "400000")
    }

    func testAnotherSavePercentIsWrittenAtOnceWithinTenSeconds() throws {
        try write("")
        let sync = makeSync()
        sync.sync(savePercent: 90, window: 1_000_000)

        sync.sync(savePercent: 80, window: 1_000_000)

        XCTAssertEqual(read(), window + "model_post_turn_compact_threshold_percent = 80 # set by Hats\n")
        XCTAssertEqual(names, [
            "codexCompact.written",
            "codexCompact.written",
        ])
        XCTAssertEqual(lines.last?.1["savePercent"], "80")
    }

    func testAForeignPercentIsAdoptedWithSaveOn() throws {
        try write("model_post_turn_compact_threshold_percent = 50\n")

        makeSync().sync(savePercent: 90, window: 1_000_000)

        XCTAssertEqual(read(), percent90 + window)
        XCTAssertEqual(names, [
            "codexCompact.adopted",
            "codexCompact.written",
        ])
        XCTAssertEqual(lines.first?.1, [
            "key": "model_post_turn_compact_threshold_percent",
            "from": "50",
        ])
    }

    func testTheSamePairIsLookedAtOnceInTenSeconds() throws {
        try write("")
        let sync = makeSync()
        sync.sync(savePercent: 90, window: 1_000_000)
        try write("model = \"gpt\"\n")

        sync.sync(savePercent: 90, window: 1_000_000)
        XCTAssertEqual(
            read(),
            "model = \"gpt\"\n",
            "the file is not read again within ten seconds"
        )

        later()
        sync.sync(savePercent: 90, window: 1_000_000)
        XCTAssertEqual(read(), "model = \"gpt\"\n" + window + percent90)
    }

    func testAClockMovedBackLooksAgain() throws {
        try write("")
        let sync = makeSync()
        sync.sync(savePercent: 90, window: 1_000_000)
        try write("model = \"gpt\"\n")

        clock = clock.addingTimeInterval(-3_600)
        sync.sync(savePercent: 90, window: 1_000_000)

        XCTAssertEqual(
            read(),
            "model = \"gpt\"\n" + window + percent90,
            "a negative interval is not a look within ten seconds"
        )
    }

    func testAFileAlreadyRightIsNotWrittenAndNotJournaled() throws {
        let text = "model = \"gpt\"\n" + window + percent90
        try write(text)
        let before = try FileManager.default.attributesOfItem(atPath: config.path)[.modificationDate] as? Date
        let dated: [FileAttributeKey: Any] = [
            .modificationDate: Date(timeIntervalSince1970: 1_000),
        ]
        try FileManager.default.setAttributes(dated, ofItemAtPath: config.path)

        makeSync().sync(savePercent: 90, window: 1_000_000)

        let after = try FileManager.default.attributesOfItem(atPath: config.path)[.modificationDate] as? Date
        XCTAssertNotNil(before)
        XCTAssertEqual(
            after,
            Date(timeIntervalSince1970: 1_000),
            "the file was not replaced"
        )
        XCTAssertEqual(read(), text)
        XCTAssertEqual(names, [])
    }

    func testAMultiLineValueOnTopIsJournaledOnceAsUnsupported() throws {
        let text = "notify = [\n  \"x\",\n]\n"
        try write(text)
        let sync = makeSync()

        sync.sync(savePercent: 90, window: 1_000_000)
        later()
        sync.sync(savePercent: 90, window: 1_000_000)

        XCTAssertEqual(read(), text)
        XCTAssertEqual(names, [
            "codexCompact.unsupported",
        ])
    }

    func testNoConfigWithTheCodexFolderIsCreatedWithBothLines() {
        makeSync().sync(savePercent: 90, window: 1_000_000)

        XCTAssertEqual(read(), window + percent90)
        XCTAssertEqual(names, [
            "codexCompact.written",
        ])
    }

    func testNoConfigWithoutTheCodexFolderCreatesNothing() throws {
        try FileManager.default.removeItem(at: config.deletingLastPathComponent())

        makeSync().sync(savePercent: 90, window: 1_000_000)

        XCTAssertFalse(FileManager.default.fileExists(atPath: config.deletingLastPathComponent().path))
        XCTAssertEqual(names, [])
    }

    func testNoConfigWithSaveOffIsCreatedWithTheWindowOnly() {
        makeSync().sync(savePercent: nil, window: 1_000_000)

        XCTAssertEqual(read(), window)
        XCTAssertEqual(names, [
            "codexCompact.written",
        ])
    }

    func testALineRemovedByHandIsWrittenBackOnTheNextLook() throws {
        try write("")
        let sync = makeSync()
        sync.sync(savePercent: 90, window: 1_000_000)
        try write("model = \"gpt\"\n")

        later()
        sync.sync(savePercent: 90, window: 1_000_000)

        XCTAssertEqual(read(), "model = \"gpt\"\n" + window + percent90)
        XCTAssertEqual(names, [
            "codexCompact.written",
            "codexCompact.written",
        ])
    }

    func testTheSameFailureIsJournaledOnceWithItsReason() throws {
        try writeNotText()
        let sync = makeSync()

        sync.sync(savePercent: 90, window: 1_000_000)
        later()
        sync.sync(savePercent: 90, window: 1_000_000)

        XCTAssertEqual(names, [
            "codexCompact.failed",
        ])
        XCTAssertEqual(lines.first?.1, [
            "reason": notTextReason,
        ])
    }

    func testAFailureReasonNamesTheConfigWhereItIsAndNotAuthJson() throws {
        try writeNotText()

        makeSync().sync(savePercent: 90, window: 1_000_000)

        let reason = lines.first?.1["reason"] ?? ""
        XCTAssertTrue(reason.hasPrefix("\(config.path) could not be written"), reason)
        XCTAssertFalse(reason.contains("~/.codex"), reason)
        XCTAssertFalse(reason.contains("auth.json"), reason)
    }

    func testASuccessBetweenTwoFailuresLetsTheSecondBeJournaled() throws {
        try writeNotText()
        let sync = makeSync()
        sync.sync(savePercent: 90, window: 1_000_000)
        try write("")
        later()
        sync.sync(savePercent: 90, window: 1_000_000)
        try writeNotText()

        later()
        sync.sync(savePercent: 90, window: 1_000_000)

        XCTAssertEqual(names, [
            "codexCompact.failed",
            "codexCompact.written",
            "codexCompact.failed",
        ])
        XCTAssertEqual(lines.last?.1["reason"], notTextReason)
    }

    func testAnUnsupportedTextAndThenAFailureAreBothJournaled() throws {
        try write("notify = [\n  \"x\",\n]\n")
        let sync = makeSync()
        sync.sync(savePercent: 90, window: 1_000_000)
        try writeNotText()

        later()
        sync.sync(savePercent: 90, window: 1_000_000)

        XCTAssertEqual(names, [
            "codexCompact.unsupported",
            "codexCompact.failed",
        ])
    }
}
