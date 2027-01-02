import XCTest
@testable import Hats

final class CodexWindowOverrideWarningTests: XCTestCase {
    private let opening = "In a trusted project Codex reads its own .codex/config.toml over the lines Hats writes: "
    private let closing = "Hats does not change project files; remove these lines there."
    private let replaces = "A window or percent line there replaces the one Hats writes. "
    private let limit = "A model_auto_compact_token_limit line there makes Codex compact at that number of tokens "
        + "inside a turn. "

    private func createOverride(_ file: String, _ keys: [String]) -> CodexCompactOverride {
        CodexCompactOverride(file: file, keys: keys)
    }

    func testNoOverrideShowsNoWarning() {
        XCTAssertNil(HatsCopy.getCodexWindowOverrideWarning([]))
    }

    func testAWindowAndAPercentAreNamedAsReplacingTheLinesOfHats() {
        let warning = HatsCopy.getCodexWindowOverrideWarning(
            [
                createOverride(
                    "/p/.codex/config.toml",
                    [
                        "model_context_window",
                        "model_post_turn_compact_threshold_percent",
                    ]
                ),
            ]
        )

        XCTAssertEqual(
            warning,
            opening + "/p/.codex/config.toml sets model_context_window, model_post_turn_compact_threshold_percent. "
                + replaces + closing
        )
    }

    func testATokenLimitIsNamedAsACompactionInsideATurn() {
        let warning = HatsCopy.getCodexWindowOverrideWarning(
            [
                createOverride(
                    "/p/.codex/config.toml",
                    [
                        "model_auto_compact_token_limit",
                    ]
                ),
            ]
        )

        XCTAssertEqual(warning, opening + "/p/.codex/config.toml sets model_auto_compact_token_limit. " + limit + closing)
    }

    func testAtMostThreeFilesAreNamedAndTheRestCounted() {
        let keys = [
            "model_context_window",
        ]
        let overrides = (1...5).map { createOverride("/p\($0)/.codex/config.toml", keys) }

        let warning = HatsCopy.getCodexWindowOverrideWarning(overrides)

        XCTAssertEqual(
            warning,
            opening + "/p1/.codex/config.toml sets model_context_window; /p2/.codex/config.toml sets "
                + "model_context_window; /p3/.codex/config.toml sets model_context_window, and 2 more. "
                + replaces + closing
        )
    }
}
