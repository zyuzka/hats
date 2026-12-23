import XCTest
@testable import Hats

final class KeepSessionsTests: XCTestCase {
    private func getWarnings(
        _ verdict: ShellEnvironment.Verdict?,
        wrote: Bool = false,
        isOn: Bool = true,
        notSaved: String? = nil
    ) -> [String] {
        var snapshot = HatsSnapshot()
        snapshot.gateway = .running
        snapshot.settings.keepsSessionsOnAccountChange = isOn
        snapshot.settingsNotSaved = notSaved
        snapshot.environment = GatewayEnvironmentReport(
            verdict: verdict,
            profilePath: "~/.zshrc",
            wrote: wrote
        )

        return HatsCopy.getKeepSessionsWarnings(snapshot)
    }

    func testTheRowSaysWhenTheSwitchIsOnButTheProfileHasNoBlock() {
        XCTAssertEqual(getWarnings(.ours), [])
        XCTAssertEqual(getWarnings(.absent, wrote: true), [])
        XCTAssertEqual(getWarnings(.foreign(value: "http://x"), isOn: false), [], "nothing was asked for")
        XCTAssertEqual(getWarnings(.oursOutdated(current: "")).count, 1)
        XCTAssertEqual(getWarnings(.foreign(value: "http://x")).count, 1)
        XCTAssertEqual(getWarnings(nil).count, 1)
    }

    func testSettingsThatWereNotSavedDoNotHideTheOtherWarning() {
        let both = getWarnings(nil, notSaved: "disk full")

        XCTAssertEqual(both.count, 2)
        XCTAssertTrue(both[0].contains("disk full"))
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
