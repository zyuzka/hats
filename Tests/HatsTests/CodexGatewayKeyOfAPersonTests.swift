import XCTest
@testable import Hats

final class CodexGatewayKeyOfAPersonTests: CodexGatewayTestCase {
    private func askWithAKey() throws -> Int {
        var request = URLRequest(url: try XCTUnwrap(URL(string: "http://127.0.0.1:\(port)/\(secret)/codex/responses")))
        request.httpMethod = "POST"
        request.httpBody = Data(#"{"input":[]}"#.utf8)
        request.setValue("Bearer sk-made-up-for-the-test", forHTTPHeaderField: "Authorization")
        var status = 0
        let answered = expectation(description: "the gateway answered")
        URLSession.shared.dataTask(with: request) { _, response, _ in
            status = (response as? HTTPURLResponse)?.statusCode ?? 0
            answered.fulfill()
        }.resume()
        wait(for: [answered], timeout: 20)

        return status
    }

    func testARequestThatAKeyShouldPayForIsRefusedAndSpendsNoSubscription() throws {
        wear("hat-work", workLogin)
        XCTAssertEqual(ask().status, 200, "a request with a login of ChatGPT goes through")
        XCTAssertEqual(seen.value.count, 1)

        let status = try askWithAKey()

        XCTAssertEqual(
            seen.value.dropFirst().map { $0.headers["chatgpt-account-id"] ?? "-" },
            [],
            "the request with an API key went to the server as the subscription of the hat"
        )
        XCTAssertTrue((400..<500).contains(status), "the client is told that the key is refused, got \(status)")
    }
}
