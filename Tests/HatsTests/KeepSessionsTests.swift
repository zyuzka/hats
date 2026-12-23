import XCTest
@testable import Hats

final class KeepSessionsTests: XCTestCase {
    private func warning(
        _ verdict: ShellEnvironment.Verdict?,
        wrote: Bool,
        isOn: Bool = true,
        isServing: Bool = true,
        notSaved: String? = nil
    ) -> String? {
        var snapshot = HatsSnapshot()
        snapshot.gateway = isServing ? .running : .failed("off")
        snapshot.settings.keepsSessionsOnAccountChange = isOn
        snapshot.settingsNotSaved = notSaved
        snapshot.environment = GatewayEnvironmentReport(
            verdict: verdict,
            profilePath: "~/.zshrc",
            wrote: wrote
        )

        return HatsCopy.getKeepSessionsWarning(snapshot)
    }

    func testTheRowSaysWhenTheSwitchIsOnButNotInForce() {
        XCTAssertNil(warning(.ours, wrote: false))
        XCTAssertNil(warning(.absent, wrote: true))
        XCTAssertNil(warning(.foreign(value: "http://x"), wrote: false, isOn: false), "nothing was asked for")
        XCTAssertNil(warning(.withdrawn, wrote: false, isServing: false))
        XCTAssertNotNil(warning(.oursOutdated(current: ""), wrote: false))
        XCTAssertNotNil(warning(.foreign(value: "http://x"), wrote: false))
        XCTAssertNotNil(warning(nil, wrote: false))
        XCTAssertTrue(warning(.ours, wrote: false, isOn: false, notSaved: "disk full")?.contains("disk full") == true)
    }

    func testSessionsAreAskedAboutTheAccountUntilTheSettingIsTurnedOn() throws {
        XCTAssertFalse(AppSettings().keepsSessionsOnAccountChange)
        let older = Data(#"{"gatewayPort": 8787}"#.utf8)
        XCTAssertFalse(try JSONDecoder().decode(AppSettings.self, from: older).keepsSessionsOnAccountChange)

        var settings = AppSettings()
        settings.keepsSessionsOnAccountChange = true
        let kept = try JSONDecoder().decode(AppSettings.self, from: JSONEncoder().encode(settings))

        XCTAssertTrue(kept.keepsSessionsOnAccountChange)
    }
}
