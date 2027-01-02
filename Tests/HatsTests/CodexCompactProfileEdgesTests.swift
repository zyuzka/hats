import XCTest
@testable import Hats

final class CodexCompactProfileEdgesTests: XCTestCase {
    private typealias Line = (String, [String: String])
    private typealias Job = () -> Void

    private let folder = FileManager.default.temporaryDirectory
        .appendingPathComponent("hats-codex-compact-edges-\(UUID().uuidString.prefix(8))")
    private var lines: [Line] = []
    private var clock = Date(timeIntervalSince1970: 1_800_000_000)
    private var jobs: [Job] = []
    private var overridesChanged = 0

    private var codex: URL { folder.appendingPathComponent("codex") }
    private var config: URL { codex.appendingPathComponent("config.toml") }
    private var fast: URL { codex.appendingPathComponent("fast.config.toml") }

    private let right = "model_context_window = 1000000 # set by Hats\n"
        + "model_post_turn_compact_threshold_percent = 90 # set by Hats\n"
    private let unsupported = "notify = [\n  \"x\",\n]\n"

    override func setUpWithError() throws {
        try FileManager.default.createDirectory(at: codex, withIntermediateDirectories: true)
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: folder)
    }

    private func makeSync(isDeferred: Bool = false) -> CodexCompactLimitSync {
        CodexCompactLimitSync(
            config: config,
            log: { [weak self] name, details in self?.lines.append((name, details)) },
            now: { [unowned self] in clock },
            inTheBackground: { [unowned self] job in isDeferred ? jobs.append(job) : job() },
            onMain: { $0() },
            whenOverridesChange: { [unowned self] in overridesChanged += 1 }
        )
    }

    private func read(_ url: URL) -> String? { try? String(contentsOf: url, encoding: .utf8) }

    private func write(_ text: String, to url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try text.write(
            to: url,
            atomically: true,
            encoding: .utf8
        )
    }

    private func writeNotText(to url: URL) throws {
        let bytes: [UInt8] = [
            0xFF,
            0xFE,
        ]
        try Data(bytes).write(to: url)
    }

    private func later() { clock = clock.addingTimeInterval(CodexCompactLimitSync.lookEvery) }

    private var names: [String] { lines.map(\.0) }

    private func writeAnOverridingProject() throws -> URL {
        let project = folder.appendingPathComponent("p")
        let own = project.appendingPathComponent(".codex/config.toml")
        try write("model_context_window = 272000\n", to: own)
        try write(right + "[projects.\"\(project.path)\"]\ntrust_level = \"trusted\"\n", to: config)

        return own
    }

    func testADanglingProfileLinkCreatesNothing() throws {
        try write(right, to: config)
        let gone = folder.appendingPathComponent("gone/x.toml")
        try FileManager.default.createSymbolicLink(
            at: codex.appendingPathComponent("x.config.toml"),
            withDestinationURL: gone
        )

        makeSync().sync(savePercent: 90, window: 1_000_000)

        XCTAssertFalse(FileManager.default.fileExists(atPath: gone.path))
        XCTAssertEqual(names, [])
    }

    func testAProfileLinkToAnotherFileLeavesThatFileAlone() throws {
        try write(right, to: config)
        let other = folder.appendingPathComponent("p/.codex/config.toml")
        try write("model = \"x\"\n", to: other)
        try FileManager.default.createSymbolicLink(
            at: codex.appendingPathComponent("x.config.toml"),
            withDestinationURL: other
        )

        makeSync().sync(savePercent: 90, window: 1_000_000)

        XCTAssertEqual(read(other), "model = \"x\"\n")
        XCTAssertEqual(names, [])
    }

    func testAnUnsupportedProfileIsJournaledOncePerFile() throws {
        try write(right, to: config)
        try write(unsupported, to: codex.appendingPathComponent("a.config.toml"))
        try write(unsupported, to: fast)
        let sync = makeSync()

        sync.sync(savePercent: 90, window: 1_000_000)
        later()
        sync.sync(savePercent: 90, window: 1_000_000)

        XCTAssertEqual(names, [
            "codexCompact.unsupported",
            "codexCompact.unsupported",
        ])
        XCTAssertEqual(lines.map { $0.1["profile"] }, [
            "a.config.toml",
            "fast.config.toml",
        ])
    }

    func testAProfileWithoutAMainFileIsEditedAndTheMainFileCreated() throws {
        try write("model = \"x\"\n", to: fast)

        makeSync().sync(savePercent: 90, window: 1_000_000)

        XCTAssertEqual(read(config), right)
        XCTAssertEqual(read(fast), "model = \"x\"\n" + right)
        XCTAssertEqual(names, [
            "codexCompact.written",
            "codexCompact.written",
        ])
    }

    func testABrokenProfileMadeAgainAfterItWasGoneIsJournaledAgain() throws {
        try write(right, to: config)
        try writeNotText(to: fast)
        let sync = makeSync()
        sync.sync(savePercent: 90, window: 1_000_000)
        try FileManager.default.removeItem(at: fast)
        later()
        sync.sync(savePercent: 90, window: 1_000_000)
        try writeNotText(to: fast)

        later()
        sync.sync(savePercent: 90, window: 1_000_000)

        XCTAssertEqual(names, [
            "codexCompact.failed",
            "codexCompact.failed",
        ])
    }

    func testAnUnreadableMainFileKeepsTheOverridesAndJournalsNoPairAgain() throws {
        let own = try writeAnOverridingProject()
        let text = try XCTUnwrap(read(config))
        let sync = makeSync()
        sync.sync(savePercent: 90, window: 1_000_000)
        try writeNotText(to: config)
        later()
        sync.sync(savePercent: 90, window: 1_000_000)
        XCTAssertEqual(sync.overrides.map(\.file), [
            own.path,
        ])

        try write(text, to: config)
        later()
        sync.sync(savePercent: 90, window: 1_000_000)

        XCTAssertEqual(names, [
            "codexCompact.overridden",
            "codexCompact.failed",
        ])
        XCTAssertEqual(overridesChanged, 1)
    }

    func testTheProjectsAreReadInTheBackgroundOneLookAtATime() throws {
        let own = try writeAnOverridingProject()
        let sync = makeSync(isDeferred: true)

        sync.sync(savePercent: 90, window: 1_000_000)
        later()
        sync.sync(savePercent: 90, window: 1_000_000)
        XCTAssertEqual(
            jobs.count,
            1,
            "a second look waits until the first is shown"
        )
        XCTAssertEqual(sync.overrides, [])

        jobs.removeFirst()()

        XCTAssertEqual(sync.overrides.map(\.file), [
            own.path,
        ])
        later()
        sync.sync(savePercent: 90, window: 1_000_000)
        XCTAssertEqual(
            jobs.count,
            1,
            "after the first look is shown the next one runs"
        )
    }

    func testAChangedListOfOverridesIsAnnouncedOnce() throws {
        _ = try writeAnOverridingProject()
        let sync = makeSync()

        sync.sync(savePercent: 90, window: 1_000_000)

        XCTAssertEqual(
            overridesChanged,
            1,
            "a new warning is drawn without waiting for another redraw"
        )
    }

    func testTheSameListOfOverridesIsNotAnnounced() throws {
        _ = try writeAnOverridingProject()
        let sync = makeSync()
        sync.sync(savePercent: 90, window: 1_000_000)

        later()
        sync.sync(savePercent: 90, window: 1_000_000)
        later()
        sync.sync(savePercent: 90, window: 1_000_000)

        XCTAssertEqual(
            overridesChanged,
            1,
            "an announcement redraws, and a redraw looks again: the same list must end it"
        )
    }

    func testAMainFileThatIsGoneClearsTheOverridesAndAnnouncesIt() throws {
        _ = try writeAnOverridingProject()
        let sync = makeSync()
        sync.sync(savePercent: 90, window: 1_000_000)
        try FileManager.default.removeItem(at: codex)

        later()
        sync.sync(savePercent: 90, window: 1_000_000)

        XCTAssertEqual(sync.overrides, [])
        XCTAssertEqual(overridesChanged, 2)
    }

    func testOnlyAFileNamedAsCodexNamesAProfileIsEdited() throws {
        try write(right, to: config)
        let named = codex.appendingPathComponent("work-old.config.toml")
        let backup = codex.appendingPathComponent("work.old.config.toml")
        try write("model = \"x\"\n", to: named)
        try write("model = \"x\"\n", to: backup)
        let before = try Data(contentsOf: backup)

        makeSync().sync(savePercent: 90, window: 1_000_000)

        XCTAssertEqual(read(named), "model = \"x\"\n" + right)
        XCTAssertEqual(try Data(contentsOf: backup), before)
    }

    func testAKeyWrittenWithAnEscapeIsTheSameKeyAndStaysOneLine() throws {
        let escaped = "\"model\\u005Fcontext_window\" = 272000\n"
        try write(escaped, to: config)
        try write(escaped, to: fast)
        let sync = makeSync()

        sync.sync(savePercent: 90, window: 1_000_000)
        later()
        sync.sync(savePercent: 90, window: 1_000_000)

        for file in [
            config,
            fast,
        ] {
            let windows = (read(file) ?? "").components(separatedBy: "\n").filter { $0.contains("context_window") }
            XCTAssertEqual(windows, [
                "model_context_window = 1000000 # set by Hats",
            ], file.lastPathComponent)
        }
    }

    func testAProfileSwappedForALinkBeforeTheRenameLeavesBothFilesAlone() throws {
        try write("model = \"x\"\n", to: fast)
        let other = folder.appendingPathComponent("p/.codex/config.toml")
        try write("model = \"y\"\n", to: other)
        var file = CodexCompactLimitSync.createFile(fast, isAProfile: true)
        let fast = fast
        file.beforeRename = {
            try? FileManager.default.removeItem(at: fast)
            try? FileManager.default.createSymbolicLink(at: fast, withDestinationURL: other)
        }

        XCTAssertThrowsError(
            try file.apply { text in
                CodexCompactLimit.getEdit(
                    text,
                    window: 1_000_000,
                    savePercent: 90,
                    mayCreate: false
                ).edit
            }
        )

        XCTAssertEqual(read(other), "model = \"y\"\n")
        XCTAssertEqual(try FileManager.default.destinationOfSymbolicLink(atPath: fast.path), other.path)
    }

    func testAnInlineTableOverTwoLinesStaysByteForByteInTheMainFileAndAProfile() throws {
        let text = "shell_environment_policy.set = { END = \"}\",\nmodel_context_window = \"old\" }\n"
        try write(text, to: config)
        try write(text, to: fast)

        makeSync().sync(savePercent: 90, window: 1_000_000)

        XCTAssertEqual(read(config), text)
        XCTAssertEqual(read(fast), text)
    }

    func testAProfileSwappedForALinkToTheSameTextBeforeTheRenameStaysALink() throws {
        try write("model = \"x\"\n", to: fast)
        let other = folder.appendingPathComponent("p/.codex/config.toml")
        try write("model = \"x\"\n", to: other)
        var file = CodexCompactLimitSync.createFile(fast, isAProfile: true)
        let fast = fast
        file.beforeRename = {
            try? FileManager.default.removeItem(at: fast)
            try? FileManager.default.createSymbolicLink(at: fast, withDestinationURL: other)
        }

        XCTAssertThrowsError(
            try file.apply { text in
                CodexCompactLimit.getEdit(
                    text,
                    window: 1_000_000,
                    savePercent: 90,
                    mayCreate: false
                ).edit
            }
        )

        XCTAssertEqual(read(other), "model = \"x\"\n")
        XCTAssertEqual(try FileManager.default.destinationOfSymbolicLink(atPath: fast.path), other.path)
    }
}
