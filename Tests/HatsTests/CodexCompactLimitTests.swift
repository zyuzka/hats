import XCTest
@testable import Hats

final class CodexCompactLimitTests: XCTestCase {
    private let window = "model_context_window = 1000000 # set by Hats\n"
    private let percent90 = "model_post_turn_compact_threshold_percent = 90 # set by Hats\n"

    private func edit(
        _ text: String?,
        window: Int = 1_000_000,
        save: Int? = 90
    ) -> CodexCompactEdit {
        CodexCompactLimit.getEdit(
            text,
            window: window,
            savePercent: save,
            mayCreate: false
        )
    }

    func testAFileWithoutOurLinesGetsTheWindowAndThePercent() {
        let result = edit("model = \"gpt\"\n")

        XCTAssertEqual(result.edit, .changed("model = \"gpt\"\n" + window + percent90))
        XCTAssertEqual(result.adopted, [])
    }

    func testTodaysFileIsAdoptedAndTheTokenLimitGoes() {
        let text = "model = \"gpt-6.3-astra\"\nmodel_reasoning_effort = \"persistent\"\n\n"
            + "model_context_window = 1000000\n\nmodel_auto_compact_token_limit = 950000\n\n"
            + "[projects.\"/a\"]\ntrust_level = \"trusted\"\n"

        let result = edit(text)

        XCTAssertEqual(result.edit, .changed(
            "model = \"gpt-6.3-astra\"\nmodel_reasoning_effort = \"persistent\"\n\n" + window + "\n\n"
                + percent90 + "[projects.\"/a\"]\ntrust_level = \"trusted\"\n"
        ))
        XCTAssertEqual(result.adopted, [
            CodexCompactAdoption(key: "model_context_window", from: "1000000"),
            CodexCompactAdoption(key: "model_auto_compact_token_limit", from: "950000"),
        ])
    }

    func testAForeignPercentIsAdoptedWithSaveOn() {
        let result = edit("model_post_turn_compact_threshold_percent = 50\n")

        XCTAssertEqual(result.edit, .changed(percent90 + window))
        XCTAssertEqual(result.adopted, [
            CodexCompactAdoption(key: "model_post_turn_compact_threshold_percent", from: "50"),
        ])
    }

    func testOurOldTokenLimitIsRemovedWithoutAnAdoption() {
        let result = edit("model_auto_compact_token_limit = 232560 # set by Hats\n")

        XCTAssertEqual(result.edit, .changed(window + percent90))
        XCTAssertEqual(result.adopted, [])
    }

    func testSaveOffKeepsTheWindowAndRemovesOnlyOurLines() {
        let ours = window + percent90 + "model_auto_compact_token_limit = 232560 # set by Hats\nmodel = \"gpt\"\n"
        let foreign = "model_post_turn_compact_threshold_percent = 50\nmodel_auto_compact_token_limit = 100000\n"

        let mine = edit(ours, save: nil)
        let theirs = edit(foreign, save: nil)

        XCTAssertEqual(mine.edit, .changed(window + "model = \"gpt\"\n"))
        XCTAssertTrue(mine.hasRemovedOurs)
        XCTAssertEqual(theirs.edit, .changed(foreign + window))
        XCTAssertFalse(theirs.hasRemovedOurs)
        XCTAssertEqual(
            theirs.adopted,
            [],
            "save off adopts nothing but the window"
        )
    }

    func testTheSaveTokensAreTheUsableWindowAtTheSavePercent() {
        XCTAssertEqual(CodexCompactLimit.getSaveTokens(window: 100_000, savePercent: 11), 10_450)
        XCTAssertEqual(CodexCompactLimit.getSaveTokens(window: 421_053, savePercent: 10), 40_000)
        XCTAssertEqual(CodexCompactLimit.getSaveTokens(window: 421_064, savePercent: 10), 40_001)
    }

    func testFortyThousandTokensWriteNoPercentLine() {
        let result = edit(
            "model = \"gpt\"\n",
            window: 421_053,
            save: 10
        )

        XCTAssertEqual(result.edit, .changed("model = \"gpt\"\nmodel_context_window = 421053 # set by Hats\n"))
    }

    func testFortyThousandAndOneTokensWriteThePercentLine() {
        let result = edit(
            "model = \"gpt\"\n",
            window: 421_064,
            save: 10
        )

        XCTAssertEqual(result.edit, .changed(
            "model = \"gpt\"\nmodel_context_window = 421064 # set by Hats\n"
                + "model_post_turn_compact_threshold_percent = 10 # set by Hats\n"
        ))
    }

    func testASmallWindowRemovesOurPercentAndLimitLines() {
        let small = "model_context_window = 100000 # set by Hats\n"
        let text = window + "model_post_turn_compact_threshold_percent = 11 # set by Hats\n"
            + "model_auto_compact_token_limit = 232560 # set by Hats\nmodel = \"gpt\"\n"

        let result = edit(
            text,
            window: 100_000,
            save: 11
        )

        XCTAssertEqual(result.edit, .changed(small + "model = \"gpt\"\n"))
        XCTAssertTrue(result.hasRemovedOurs)
    }

    func testASmallWindowLeavesForeignLinesAlone() {
        let foreign = "model_post_turn_compact_threshold_percent = 50\nmodel_auto_compact_token_limit = 100000\n"

        let result = edit(
            foreign,
            window: 100_000,
            save: 11
        )

        XCTAssertEqual(result.edit, .changed(foreign + "model_context_window = 100000 # set by Hats\n"))
        XCTAssertFalse(result.hasRemovedOurs)
        XCTAssertEqual(result.adopted, [])
    }

    func testAForeignWindowIsAdoptedEvenWithSaveOff() {
        let result = edit("model_context_window = 272000\n", save: nil)

        XCTAssertEqual(result.edit, .changed(window))
        XCTAssertEqual(result.adopted, [
            CodexCompactAdoption(key: "model_context_window", from: "272000"),
        ])
    }

    func testAnotherWindowRewritesOurLine() {
        let result = edit(window + percent90, window: 400_000)

        XCTAssertEqual(result.edit, .changed("model_context_window = 400000 # set by Hats\n" + percent90))
    }

    func testAFileAlreadyRightIsUnchanged() {
        XCTAssertEqual(edit("model = \"gpt\"\n" + window + percent90).edit, .unchanged)
        XCTAssertEqual(edit(window + "x = 1\n", save: nil).edit, .unchanged)
    }

    func testNoFileStaysNoFileWithoutTheCodexFolder() {
        XCTAssertEqual(edit(nil).edit, .unchanged)
    }

    func testNoFileBecomesOneWithTheCodexFolder() {
        let result = CodexCompactLimit.getEdit(
            nil,
            window: 1_000_000,
            savePercent: 90,
            mayCreate: true
        )

        XCTAssertEqual(result.edit, .changed(window + percent90))
    }

    func testAMultiLineValueOnTopIsUnsupported() {
        XCTAssertEqual(edit("notify = [\n  \"x\",\n]\n").edit, .unsupported)
    }

    func testKeysInsideATableAreNotTouched() {
        let table = "[profiles.fast]\nmodel_context_window = 272000\nmodel_auto_compact_token_limit = 100000\n"

        let result = edit("model = \"gpt\"\n" + table)

        XCTAssertEqual(result.edit, .changed("model = \"gpt\"\n" + window + percent90 + table))
        XCTAssertEqual(result.adopted, [])
    }

    func testOtherLinesStayByteForByte() throws {
        let head = "# my notes\r\nmodel = \"gpt\"  # keep\r\nopenai_base_url = \"http://127.0.0.1:8788/s/codex\"\r\n"
        let tail = "[tui]\r\nfullscreen = true\r\n"

        let result = edit(head + "model_auto_compact_token_limit = 950000\r\n" + tail)

        guard case .changed(let text) = result.edit else { return XCTFail("expected a change") }
        XCTAssertEqual(
            text,
            head + "model_context_window = 1000000 # set by Hats\r\n"
                + "model_post_turn_compact_threshold_percent = 90 # set by Hats\r\n" + tail
        )
    }

    func testAnInlineTableOverTwoLinesWithABraceInAStringStaysByteForByte() {
        let text = "shell_environment_policy.set = { END = \"}\",\nmodel_context_window = \"old\" }\n"

        XCTAssertEqual(edit(text).edit, .unsupported)
    }

    func testARealKeyAfterABraceInAStringIsStillEdited() {
        let head = "shell_environment_policy.set = { END = \"{\" }\n"

        let result = edit(head + "model_context_window = 272000\n")

        XCTAssertEqual(result.edit, .changed(head + window + percent90))
        XCTAssertEqual(result.adopted, [
            CodexCompactAdoption(key: "model_context_window", from: "272000"),
        ])
    }

    func testTheSaveTokensAreRoundedUpLikeCodexAtTheFortyThousandBoundary() {
        XCTAssertEqual(CodexCompactLimit.getSaveTokens(window: 105_264, savePercent: 40), 40_000)
        XCTAssertTrue(CodexCompactLimit.isTooSmall(window: 105_264, savePercent: 40))
        XCTAssertEqual(CodexCompactLimit.getSaveTokens(window: 105_265, savePercent: 40), 40_001)
        XCTAssertFalse(CodexCompactLimit.isTooSmall(window: 105_265, savePercent: 40))
    }

    func testAnAdoptedValueIsJournaledWithoutTheUsersComment() {
        let result = edit("model_context_window = 272000 # личная заметка\n")

        XCTAssertEqual(result.adopted, [
            CodexCompactAdoption(key: "model_context_window", from: "272000"),
        ])
        XCTAssertEqual(
            edit("model_context_window = \"a#b\" # note\n").adopted.first?.from,
            "\"a#b\"",
            "a # inside a string is part of the value"
        )
    }

    func testOnlyANumberWithTheMarkIsOurs() {
        XCTAssertTrue(CodexCompactLimit.isOurs("332500 # set by Hats"))
        XCTAssertTrue(CodexCompactLimit.isOurs("332500    #   set by Hats"))
        XCTAssertFalse(CodexCompactLimit.isOurs("332500"))
        XCTAssertFalse(CodexCompactLimit.isOurs("332500 # mine"))
        XCTAssertFalse(CodexCompactLimit.isOurs("\"332500\" # set by Hats"))
        XCTAssertFalse(CodexCompactLimit.isOurs("-5 # set by Hats"))
        XCTAssertFalse(CodexCompactLimit.isOurs("# set by Hats"))
    }
}
