import XCTest
@testable import Hats

final class QuestionFromAClickTests: XCTestCase {
    func testAQuestionOfASwitchOpensAfterTheClickIsOver() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let questions = [
            (
                "AppDelegate+CodexGatewayActions",
                "func setCodexGateway(enabled: Bool) {\n        RunLoop.main.perform { [weak self] in\n"
                    + "            self?.askBeforeTheCodexThreadsLoseTheGateway("
            ),
            (
                "AppDelegate+Actions",
                "sayItCouldNotSave: { error in\n                RunLoop.main.perform { HatDialogs.present(error,"
            ),
            (
                "AppDelegate+Menu",
                "RunLoop.main.perform { HatDialogs.present(error, title: \"Could not change the login item\") }"
            ),
            (
                "AppDelegate+Gateway",
                "func openLog() {\n        RunLoop.main.perform {\n            LogOpening.open("
            ),
        ]

        for (file, call) in questions {
            let source = try String(contentsOf: root.appendingPathComponent("Sources/Hats/\(file).swift"), encoding: .utf8)
            XCTAssertTrue(source.contains(call), "\(file): a question opened inside the click takes no clicks and no keys")
        }
    }
}
