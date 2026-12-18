import XCTest
@testable import Hats

final class CodexCompactProfilesTests: XCTestCase {
    private typealias Line = (String, [String: String])

    private let folder = FileManager.default.temporaryDirectory
        .appendingPathComponent("hats-codex-compact-profiles-\(UUID().uuidString.prefix(8))")
    private var lines: [Line] = []
    private var clock = Date(timeIntervalSince1970: 1_800_000_000)

    private var codex: URL { folder.appendingPathComponent("codex") }
    private var config: URL { codex.appendingPathComponent("config.toml") }
    private var fast: URL { codex.appendingPathComponent("fast.config.toml") }

    private let window = "model_context_window = 1000000 # set by Hats\n"
    private let percent90 = "model_post_turn_compact_threshold_percent = 90 # set by Hats\n"
    private var right: String { window + percent90 }

    override func setUpWithError() throws {
        try FileManager.default.createDirectory(at: codex, withIntermediateDirectories: true)
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: folder)
    }

    private func makeSync(config: URL? = nil) -> CodexCompactLimitSync {
        CodexCompactLimitSync(
            config: config ?? self.config,
            log: { [weak self] name, details in self?.lines.append((name, details)) },
            now: { [unowned self] in clock }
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

    private func later() { clock = clock.addingTimeInterval(CodexCompactLimitSync.lookEvery) }

    private var names: [String] { lines.map(\.0) }

    private func createProject(_ name: String, trust: String = "trusted") throws -> URL {
        let project = folder.appendingPathComponent(name)
        try FileManager.default.createDirectory(at: project, withIntermediateDirectories: true)
        try write(right + "[projects.\"\(project.path)\"]\ntrust_level = \"\(trust)\"\n", to: config)

        return project
    }

    func testAProfileWithoutOurLinesGetsBothAndAWrittenLineWithItsName() throws {
        try write(right, to: config)
        try write("model = \"x\"\n", to: fast)

        makeSync().sync(savePercent: 90, window: 1_000_000)

        XCTAssertEqual(read(fast), "model = \"x\"\n" + window + percent90)
        XCTAssertEqual(read(config), right)
        XCTAssertEqual(names, [
            "codexCompact.written",
        ])
        XCTAssertEqual(lines.first?.1, [
            "file": "fast.config.toml",
            "window": "1000000",
            "savePercent": "90",
        ])
    }

    func testAForeignWindowInAProfileIsTakenOverWithItsName() throws {
        try write("model = \"gpt\"\n", to: config)
        try write("model_context_window = 272000\n", to: fast)

        makeSync().sync(savePercent: 90, window: 1_000_000)

        XCTAssertEqual(read(fast), window + percent90)
        XCTAssertEqual(read(config), "model = \"gpt\"\n" + window + percent90)
        XCTAssertEqual(names, [
            "codexCompact.written",
            "codexCompact.adopted",
            "codexCompact.written",
        ])
        XCTAssertNil(lines.first?.1["file"], "the main file keeps its lines without a file detail")
        XCTAssertEqual(lines.dropFirst().first?.1, [
            "file": "fast.config.toml",
            "key": "model_context_window",
            "from": "272000",
        ])
    }

    func testSaveOffRemovesOurPercentLineFromAProfileAndKeepsTheWindow() throws {
        try write(window, to: config)
        try write("model = \"x\"\n" + window + percent90, to: fast)

        makeSync().sync(savePercent: nil, window: 1_000_000)

        XCTAssertEqual(read(fast), "model = \"x\"\n" + window)
        XCTAssertEqual(names, [
            "codexCompact.removed",
        ])
        XCTAssertEqual(lines.first?.1["reason"], "saveOff")
        XCTAssertEqual(lines.first?.1["file"], "fast.config.toml")
    }

    func testNoProfileFileCreatesNoProfile() throws {
        try write(right, to: config)

        makeSync().sync(savePercent: 90, window: 1_000_000)

        let files = try FileManager.default.contentsOfDirectory(atPath: codex.path)
        XCTAssertEqual(files, [
            "config.toml",
        ])
        XCTAssertEqual(names, [])
    }

    func testOnlyProfileFilesOfTheCodexFolderAreTaken() throws {
        try write(right, to: config)
        let hidden = codex.appendingPathComponent(".x.config.toml")
        let nested = codex.appendingPathComponent("sub/y.config.toml")
        let other = codex.appendingPathComponent("notes.toml")
        try write("model = \"x\"\n", to: hidden)
        try write("model = \"x\"\n", to: nested)
        try write("model = \"x\"\n", to: other)
        try FileManager.default.createDirectory(
            at: codex.appendingPathComponent("folder.config.toml"),
            withIntermediateDirectories: true
        )

        makeSync().sync(savePercent: 90, window: 1_000_000)

        XCTAssertEqual(read(hidden), "model = \"x\"\n")
        XCTAssertEqual(read(nested), "model = \"x\"\n")
        XCTAssertEqual(read(other), "model = \"x\"\n")
        XCTAssertEqual(names, [])
    }

    func testAFailedProfileLetsTheOthersBeWrittenAndIsJournaledOnce() throws {
        try write(right, to: config)
        let bytes: [UInt8] = [
            0xFF,
            0xFE,
        ]
        try Data(bytes).write(to: codex.appendingPathComponent("a.config.toml"))
        try write("model = \"x\"\n", to: fast)
        let sync = makeSync()

        sync.sync(savePercent: 90, window: 1_000_000)
        later()
        sync.sync(savePercent: 90, window: 1_000_000)

        XCTAssertEqual(read(fast), "model = \"x\"\n" + window + percent90)
        XCTAssertEqual(names, [
            "codexCompact.failed",
            "codexCompact.written",
        ])
        XCTAssertEqual(lines.first?.1["file"], "a.config.toml")
        XCTAssertNotNil(lines.first?.1["reason"])
    }

    func testAFailedProfileDoesNotHideAFailureOfTheMainFile() throws {
        let bytes: [UInt8] = [
            0xFF,
            0xFE,
        ]
        try Data(bytes).write(to: config)
        try Data(bytes).write(to: fast)

        makeSync().sync(savePercent: 90, window: 1_000_000)

        XCTAssertEqual(names, [
            "codexCompact.failed",
            "codexCompact.failed",
        ])
        XCTAssertEqual(lines.map { $0.1["file"] }, [
            nil,
            "fast.config.toml",
        ])
    }

    func testATrustedProjectThatSetsAKeyIsJournaledOnceAndLeftAlone() throws {
        let project = try createProject("p")
        let own = project.appendingPathComponent(".codex/config.toml")
        let text = "model_context_window = 272000\n"
        try write(text, to: own)
        let sync = makeSync()

        sync.sync(savePercent: 90, window: 1_000_000)
        later()
        sync.sync(savePercent: 90, window: 1_000_000)

        XCTAssertEqual(read(own), text)
        XCTAssertEqual(names, [
            "codexCompact.overridden",
        ])
        XCTAssertEqual(lines.first?.1, [
            "file": own.path,
            "keys": "model_context_window",
        ])
        XCTAssertEqual(sync.overrides, [
            CodexCompactOverride(
                file: own.path,
                keys: [
                    "model_context_window",
                ]
            ),
        ])
    }

    func testAnOverrideGoneFromTheProjectClearsTheWarningAndANewPairIsJournaled() throws {
        let project = try createProject("p")
        let own = project.appendingPathComponent(".codex/config.toml")
        try write("model_context_window = 272000\n", to: own)
        let sync = makeSync()
        sync.sync(savePercent: 90, window: 1_000_000)

        try write("model = \"x\"\n", to: own)
        later()
        sync.sync(savePercent: 90, window: 1_000_000)
        XCTAssertEqual(sync.overrides, [])

        try write("model_post_turn_compact_threshold_percent = 50\nmodel_auto_compact_token_limit = 1\n", to: own)
        later()
        sync.sync(savePercent: 90, window: 1_000_000)

        XCTAssertEqual(names, [
            "codexCompact.overridden",
            "codexCompact.overridden",
        ])
        XCTAssertEqual(lines.last?.1["keys"], "model_post_turn_compact_threshold_percent,model_auto_compact_token_limit")
    }

    func testAnUntrustedProjectIsNotLookedAt() throws {
        let project = try createProject("p", trust: "untrusted")
        try write("model_context_window = 272000\n", to: project.appendingPathComponent(".codex/config.toml"))
        let sync = makeSync()

        sync.sync(savePercent: 90, window: 1_000_000)

        XCTAssertEqual(names, [])
        XCTAssertEqual(sync.overrides, [])
    }

    func testAProjectWhoseFileIsTheMainFileIsSkipped() throws {
        let home = folder.appendingPathComponent("home")
        let main = home.appendingPathComponent(".codex/config.toml")
        try write(right + "[projects.\"\(home.path)\"]\ntrust_level = \"trusted\"\n", to: main)
        let sync = makeSync(config: main)

        sync.sync(savePercent: 90, window: 1_000_000)

        XCTAssertEqual(names, [])
        XCTAssertEqual(sync.overrides, [])
    }

    func testTheWarningNamesEveryFileAndItsKeys() {
        let warning = HatsCopy.getCodexWindowOverrideWarning(
            [
                CodexCompactOverride(
                    file: "/p/.codex/config.toml",
                    keys: [
                        "model_context_window",
                        "model_post_turn_compact_threshold_percent",
                    ]
                ),
            ]
        )

        XCTAssertEqual(
            warning,
            "In a trusted project Codex reads its own .codex/config.toml over the lines Hats writes: "
                + "/p/.codex/config.toml sets model_context_window, model_post_turn_compact_threshold_percent. "
                + "Hats does not change project files; remove these lines there to let the Hats window count."
        )
        XCTAssertNil(HatsCopy.getCodexWindowOverrideWarning([]))
    }
}
