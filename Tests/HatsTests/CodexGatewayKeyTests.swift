import NIOHTTP1
import XCTest
@testable import Hats

final class CodexGatewayKeyTests: CodexGatewayTestCase {
    private let key = "sk-made-up-for-the-test"

    private func createToken(product: String?) -> String {
        var claims = ["user_id": "service-account-one"]
        claims["wif_product"] = product

        return CodexFixture.jwt(["session_id": "family-one", CodexIdentity.authClaim: claims])
    }

    func testAKeyIsSeenInAnySpellingAndALoginIsNotTakenForOne() {
        let rows: [([(String, String)], Bool)] = [
            ([("Authorization", "Bearer \(key)")], true),
            ([("authorization", "bearer \(key.uppercased())")], true),
            ([("AUTHORIZATION", "  Bearer   Sk-Proj-made-up ")], true),
            ([("Authorization", key)], true),
            ([("Authorization", "Bearer eyJ.made.up"), ("Authorization", "Bearer \(key)")], true),
            ([("Authorization", "Bearer \(createToken(product: "api"))")], true),
            ([("Authorization", "Bearer \(createToken(product: "chatgpt"))")], false),
            ([("Authorization", "Bearer \(createToken(product: nil))")], false),
            ([("Authorization", "Bearer \(token(workLogin))")], false),
            ([("Authorization", "Bearer eyJhbGci.sk-inside.made-up")], false),
            ([("Authorization", "Bearer task-sk-made-up")], false),
            ([("Authorization", "Bearer ")], false),
            ([("X-Note", "Bearer \(key)")], false),
            ([], false),
        ]
        for (headers, isAKey) in rows {
            XCTAssertEqual(CodexGatewayKey.isCarried(by: HTTPHeaders(headers)), isAKey, "\(headers)")
        }
    }

    func testEveryPathOfTheGatewayRefusesAKey() {
        wear("hat-work", workLogin)
        for (path, method) in CodexGatewayPaths.forwarded {
            let reply = ask(
                "codex/\(path)",
                method: method,
                headers: ["Authorization": "bearer \(key.uppercased())"]
            )

            XCTAssertEqual(reply.status, 400, path)
        }
        XCTAssertTrue(seen.value.isEmpty, "nothing was sent")
    }

    func testTheRefusalSaysWhatToDoAndNowhereRepeatsTheKey() {
        wear("hat-work", workLogin)

        let reply = ask(headers: ["Authorization": "Bearer \(key)", "session-id": "thread-1"])

        XCTAssertTrue(reply.body.contains("Remove the key"), reply.body)
        XCTAssertTrue(reply.body.contains("invalid_request_error"), reply.body)
        XCTAssertFalse(reply.body.contains(key))
        XCTAssertFalse(reply.headers.values.contains { "\($0)".contains(key) })
        XCTAssertEqual(journaled.value.map(\.operation), ["codexGateway.keyRefused"])
        XCTAssertEqual(journaled.value.map(\.line), [["path": "responses"]])
        XCTAssertEqual(state.threadIDs, [], "a refused thread does not depend on the gateway")
    }

    func testARequestWithALoginStillGoesThroughAfterARefusal() {
        wear("hat-work", workLogin)
        XCTAssertEqual(ask(headers: ["Authorization": "Bearer \(key)"]).status, 400)

        XCTAssertEqual(ask().status, 200)
        XCTAssertEqual(lastSeen?.headers["chatgpt-account-id"], "acct-work")
    }
}
