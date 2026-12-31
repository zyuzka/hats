import XCTest
@testable import Hats

final class PreviousLoginNoticeTests: XCTestCase {
    private func createError(hat: String = "b") -> PreviousLoginTooLarge {
        PreviousLoginTooLarge(
            hat: hat,
            isHatLive: true,
            owner: "a",
            cause: "why",
            size: LiveLoginTooLarge(loginBytes: 4200, commandBytes: 4300)
        )
    }

    private func createOutcome(notifies: Bool = true) -> AutoSwitchOutcome {
        AutoSwitchOutcome(decision: .hold, record: nil, notifies: notifies)
    }

    func testTheErrorIsToldOnceForACase() {
        var notice = PreviousLoginNotice()

        XCTAssertEqual(
            notice.findUntold(createError(), of: createOutcome())?.body,
            createError().localizedDescription
        )
        XCTAssertNil(notice.findUntold(createError(), of: createOutcome()), "the next poll says nothing more")
        XCTAssertNotNil(notice.findUntold(createError(hat: "c"), of: createOutcome()), "another hat is another case")

        notice.forget()
        XCTAssertNotNil(notice.findUntold(createError(hat: "c"), of: createOutcome()), "a hat was put on in between")
    }

    func testOtherErrorsAndSilentNoticesSayNothing() {
        var notice = PreviousLoginNotice()

        XCTAssertNil(notice.findUntold(SwitchError.identityUnknown, of: createOutcome()))
        XCTAssertNil(notice.findUntold(createError(), of: createOutcome(notifies: false)))
        XCTAssertNotNil(notice.findUntold(createError(), of: createOutcome()), "an untold one is not counted as told")
    }

    func testTheAppPostsItAndForgetsItAfterAChange() throws {
        let sources = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Sources/Hats")
        func read(_ name: String) throws -> String {
            try String(contentsOf: sources.appendingPathComponent("\(name).swift"), encoding: .utf8)
        }
        let automatic = try read("AppDelegate+AutoSwitch")

        XCTAssertTrue(automatic.contains("""
            if let notice = previousLoginNotice.findUntold(error, of: outcome) {
                            Notifier.postShownInFront(title: notice.title, body: notice.body)
            """))
        XCTAssertTrue(automatic.contains("case .success(true):\n            previousLoginNotice.forget()"))
        XCTAssertTrue(try read("AppDelegate+HandWear").contains("previousLoginNotice.forget()"))
    }
}
