import XCTest
@testable import Hats

final class ClaudeOwnerTests: XCTestCase {
    private func pair(_ account: String, _ organization: String? = nil) throws -> ClaudeOwner {
        try XCTUnwrap(ClaudeOwner(account: account, organization: organization))
    }

    private func payload(_ oauth: [String: Any]) throws -> CredentialPayload {
        CredentialPayload(raw: try JSONSerialization.data(withJSONObject: ["claudeAiOauth": oauth]))
    }

    func testTheComparisonHasThreeAnswers() throws {
        let mine = try pair("p", "o")
        let rows: [(ClaudeOwner?, ClaudeOwner?, OwnerMatch)] = try [
            (mine, pair("p", "o"), .same),
            (mine, pair("p", "o2"), .another),
            (mine, pair("p2", "o"), .another),
            (mine, pair("p"), .unknown),
            (pair("p"), mine, .unknown),
            (pair("p"), pair("p"), .unknown),
            (mine, pair("p2"), .another),
            (pair("p2"), mine, .another),
            (mine, nil, .unknown),
            (nil, mine, .unknown),
            (nil, nil, .unknown),
        ]
        for (index, row) in rows.enumerated() {
            XCTAssertEqual(ClaudeOwner.compare(row.0, row.1), row.2, "row \(index)")
        }
    }

    func testBlankAndForeignValuesAreAbsent() throws {
        XCTAssertNil(ClaudeOwner(account: " \n", organization: "o"))
        XCTAssertNil(ClaudeOwner(account: nil, organization: "o"))
        XCTAssertNil(ClaudeOwner(account: 7, organization: "o"))
        XCTAssertEqual(try pair(" p ", "  "), try pair("p"))
    }

    func testThePairIsReadFromTheLogin() throws {
        let read = try payload(["accessToken": "t", "accountUuid": "p", "organizationUuid": "o"])

        XCTAssertEqual(read.owner, try pair("p", "o"))
    }

    func testAnUnreadablePairDoesNotCostTheLogin() throws {
        let read = try payload([
            "accessToken": "t",
            "refreshToken": "r-t",
            "accountUuid": 7,
            "organizationUuid": ["x"],
        ])

        XCTAssertNil(read.owner)
        XCTAssertEqual(read.accessToken, "t")
        XCTAssertEqual(read.oauth?.refreshToken, "r-t")
    }

    func testThePairAndTheNameAreReadFromTheIdentity() throws {
        let identity = CLIIdentity(
            oauthAccount: [
                "accountUuid": .string("p"),
                "organizationUuid": .string("o"),
                "organizationName": .string("Work"),
            ],
            userID: nil
        )

        XCTAssertEqual(NamedOwner.of(identity), NamedOwner(owner: try pair("p", "o"), organization: "Work"))
        XCTAssertNil(NamedOwner.of(nil))
    }

    func testAnAnswerWithoutAnOrganizationIsCompletedOnlyForTheSameAccount() throws {
        XCTAssertEqual(try pair("p").completed(by: try pair("p", "o")), try pair("p", "o"))
        XCTAssertEqual(try pair("p").completed(by: try pair("q", "o")), try pair("p"))
        XCTAssertEqual(try pair("p", "o").completed(by: try pair("p", "o2")), try pair("p", "o"))
    }
}
