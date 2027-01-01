import XCTest
@testable import Hats

final class CodexConfigOfThePersonTests: XCTestCase {
    private let home = CodexFixture.home()
    private let secret = String(repeating: "7a", count: 32)
    private lazy var run = CodexGatewayRun(broker: CodexGatewayDesk(
        desk: CodexDesk(world: FakeCodexServer().world(home: home, keychain: FakeKeychain())),
        state: CodexGatewayState()
    ))
    private var clock = Date(timeIntervalSince1970: 1_800_000_000)

    private lazy var config = """
    # the settings of a person
    model = "gpt"
    approval_policy = "on-request"   # asks first
    sandbox_mode = "read-only"

    [sandbox_workspace_write]
    network_access = false

    [mcp_servers.one]
    command = "one"
    args = ["--port", "1"]

    [mcp_servers.one.env]
    NAME = "made-up"

    [projects."\(home.url.path)/p"]
    trust_level = "untrusted"

    """

    override func setUpWithError() throws {
        try super.setUpWithError()
        try Data(config.utf8).write(to: home.config)
    }

    override func tearDown() {
        run.stop()
        try? FileManager.default.removeItem(at: home.url)
    }

    private func read() throws -> String { try String(contentsOf: home.config, encoding: .utf8) }

    private func getLinesOfThePerson(besides marker: String) throws -> String {
        try read().components(separatedBy: "\n").filter { !$0.contains(marker) }.joined(separator: "\n")
    }

    func testTheLimitOfTheWindowLeavesSandboxApprovalsServersAndTrustAsTheyWere() throws {
        let sync = CodexCompactLimitSync(
            config: home.config,
            log: { _, _ in },
            now: { [unowned self] in clock },
            inTheBackground: { $0() },
            onMain: { $0() },
            whenOverridesChange: {}
        )

        sync.sync(savePercent: 90, window: 1_000_000)
        XCTAssertTrue(try read().contains("model_context_window = 1000000 \(CodexCompactLimit.mark)"), "Hats wrote")
        XCTAssertEqual(try getLinesOfThePerson(besides: CodexCompactLimit.mark), config)

        clock += CodexCompactLimitSync.lookEvery
        sync.sync(savePercent: nil, window: 1_000_000)
        XCTAssertFalse(try read().contains("model_post_turn_compact_threshold_percent"), "Hats took its line away")
        XCTAssertEqual(try getLinesOfThePerson(besides: CodexCompactLimit.mark), config)
    }

    func testTheGatewayLeavesSandboxApprovalsServersAndTrustAsTheyWere() throws {
        var created = false
        XCTAssertTrue(run.serve(port: 0, secret: secret, recheck: false, createdByHats: &created).isServing)
        XCTAssertTrue(try read().contains("openai_base_url = "), "Hats wrote")
        XCTAssertEqual(try getLinesOfThePerson(besides: "openai_base_url"), config)

        run.retire(secret: secret, createdByHats: &created)
        XCTAssertEqual(try read(), config)
    }
}
