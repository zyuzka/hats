import XCTest
@testable import Hats

final class CodexGatewayKeyOfAPersonTests: CodexGatewayTestCase {
    private func askWithAKey(_ key: String) throws -> Int {
        var request = URLRequest(url: try XCTUnwrap(URL(string: "http://127.0.0.1:\(port)/\(secret)/codex/responses")))
        request.httpMethod = "POST"
        request.httpBody = Data(#"{"input":[]}"#.utf8)
        request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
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

        let status = try askWithAKey("sk-made-up-for-the-test")

        XCTAssertEqual(
            seen.value.dropFirst().map { $0.headers["chatgpt-account-id"] ?? "-" },
            [],
            "the request with an API key went to the server as the subscription of the hat"
        )
        XCTAssertTrue((400..<500).contains(status), "the client is told that the key is refused, got \(status)")
    }

    func testTheKeyOfAServiceAccountIsRefusedAndSpendsNoSubscription() throws {
        wear("hat-work", workLogin)
        let key = CodexFixture.jwt([
            "iss": "https://auth.api.openai.org",
            "session_id": "family-one",
            "https://api.openai.com/auth": ["user_id": "service-account-one", "wif_product": "api"],
        ])

        XCTAssertEqual(try askWithAKey(key), 400)

        XCTAssertEqual(seen.value.count, 0, "nothing was sent")
    }

    func testALoginOfChatGPTWithoutAnAccountHeaderGoesThrough() throws {
        wear("hat-work", workLogin)

        XCTAssertEqual(try askWithAKey(token(workLogin)), 200)

        XCTAssertEqual(seen.value.count, 1)
    }
}
