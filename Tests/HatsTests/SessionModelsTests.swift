import XCTest
@testable import Hats

final class SessionModelsTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func session(_ model: String?, window: Int? = 1_000_000, hoursAgo: Double = 1) -> SessionWindow {
        SessionWindow(
            session: "s",
            cwd: nil,
            title: nil,
            model: model,
            tokens: 1,
            window: window,
            percent: window == nil ? nil : 0,
            state: .read,
            measuredAt: now.addingTimeInterval(-hoursAgo * 3600)
        )
    }

    func testTheModelsAreThoseWithAWindowOf1MOfTheLastDay() {
        var models = SessionModels()

        models.note([
            session("claude-opus-5-6"),
            session("claude-sonnet-5-6-20261215", hoursAgo: 23),
            session("claude-opus-5-5", hoursAgo: 25),
            session("claude-haiku-5-5", window: 200_000),
            session("claude-haiku-4-5", window: nil),
            session("claude-opus-6", window: nil),
            session("claude-opus-5-6\n"),
            session("two\nlines"),
            session(nil),
        ])

        XCTAssertEqual(models.getRecent(at: now), ["claude-opus-5-6", "claude-sonnet-5-6", "claude-opus-6"])
    }

    func testAModelStaysAfterItsSessionEndsOrCompactsUntilADayPasses() {
        var models = SessionModels()
        models.note([session("claude-opus-5-6", hoursAgo: 2), session("claude-opus-5-6", hoursAgo: 9)])

        models.note([])

        XCTAssertEqual(models.getRecent(at: now), ["claude-opus-5-6"])
        XCTAssertEqual(models.getRecent(at: now.addingTimeInterval(23 * 3600)), [])
    }
}
