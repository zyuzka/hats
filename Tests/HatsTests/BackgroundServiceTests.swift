@testable import Hats
import XCTest

final class BackgroundServiceTests: XCTestCase {
    func testTheBackgroundServiceStandsForItsSessionsWhenTheGatewayStops() {
        let service = "/Users/x/.local/bin/claude daemon run --origin transient"
        let spare = "claude bg-spare --bg-spare /tmp/cc-daemon-502/spare/1.claim.sock"
        let table: ([String]) -> String? = { asked in
            asked.contains("pid=,comm=")
                ? "10 /Users/x/.local/bin/claude\n11 claude bg-spare\n12 claude bg-spare\n"
                : "10 00:20 \(service)\n11 00:19 \(spare)\n12 00:19 \(spare)\n"
        }
        let address = [ShellEnvironment.baseURLName: "http://127.0.0.1:8787"]
        let sessions = SessionDiscovery.everySessionThatHoldsAPort(
            readingTheProcessTable: table,
            readingTheEnvironment: { pid, _ in .read(pid == 10 ? address : [:]) },
            readingTheArguments: { _ in nil }
        )

        XCTAssertEqual(sessions?.map(\.pid), [10], "the question before quitting counts the service once")
        XCTAssertEqual(GatewayRetirement.dependants(on: 8787, among: sessions ?? []).map(\.pid), [10],
                       "Claude Code 2.1.358 keeps the address in the service only, and the names of a "
                           + "background session and of an empty spare are the same")
    }
}
