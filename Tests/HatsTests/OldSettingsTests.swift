import XCTest
@testable import Hats

private enum Old {
    enum AutoSwitchCause: String, Codable, Equatable {
        case reachedALimit
        case usageCouldNotBeRead
    }

    struct AutoSwitchPolicy: Codable, Equatable {
        var isOn = false
        var sessionThresholdPercent: Int? = 90
        var weeklyThresholdPercent: Int? = 95
        var order: [String] = []
        var notifies = true
    }

    struct AutoSwitchRecord: Codable, Equatable {
        let firedAt: Date
        let from: String
        let to: String
        let limit: UsageLimit?
        let resetsAt: Date?
        var cause: AutoSwitchCause?
        var seenInPopover = false
    }

    struct Release041: Decodable {
        var gatewayPort = 8787
        var isGatewayEnabled = true
        var autoSwitch = AutoSwitchPolicy()
        var autoSwitchRecord: AutoSwitchRecord?
        var foreignProfileResolution = ForeignProfileResolution.undecided
        var gatewaySettleSeconds = 0
        var showsHatNameInTheMenuBar = true
        var blinksTheCursorInTheMenuBar = true

        enum CodingKeys: String, CodingKey {
            case gatewayPort, isGatewayEnabled, autoSwitch, autoSwitchRecord, foreignProfileResolution
            case gatewaySettleSeconds, showsHatNameInTheMenuBar, blinksTheCursorInTheMenuBar
        }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            gatewayPort = try c.decodeIfPresent(Int.self, forKey: .gatewayPort) ?? 8787
            isGatewayEnabled = try c.decodeIfPresent(Bool.self, forKey: .isGatewayEnabled) ?? true
            autoSwitch = try c.decodeIfPresent(AutoSwitchPolicy.self, forKey: .autoSwitch) ?? AutoSwitchPolicy()
            autoSwitchRecord = try c.decodeIfPresent(AutoSwitchRecord.self, forKey: .autoSwitchRecord)
            let resolution = try c.decodeIfPresent(ForeignProfileResolution.self, forKey: .foreignProfileResolution)
            foreignProfileResolution = resolution ?? .undecided
            gatewaySettleSeconds = try c.decodeIfPresent(Int.self, forKey: .gatewaySettleSeconds) ?? 0
            showsHatNameInTheMenuBar =
                try c.decodeIfPresent(Bool.self, forKey: .showsHatNameInTheMenuBar) ?? true
            blinksTheCursorInTheMenuBar =
                try c.decodeIfPresent(Bool.self, forKey: .blinksTheCursorInTheMenuBar) ?? true
        }
    }

    struct Commitcd480a6: Decodable {
        let shared: Release041
        var pluginVersionToldAbout: String?
        var limitThresholds = LimitThresholds()
        var popoverTab = Tool.claudeCode
        var codexAutoSwitch = AutoSwitchPolicy()
        var codexAutoSwitchRecord: AutoSwitchRecord?
        var contextThresholds = ContextThresholds()

        enum CodingKeys: String, CodingKey {
            case pluginVersionToldAbout, limitThresholds, popoverTab, codexAutoSwitch, codexAutoSwitchRecord
            case contextThresholds
        }

        init(from decoder: Decoder) throws {
            shared = try Release041(from: decoder)
            let c = try decoder.container(keyedBy: CodingKeys.self)
            pluginVersionToldAbout = try c.decodeIfPresent(String.self, forKey: .pluginVersionToldAbout)
            contextThresholds = (try? c.decode(ContextThresholds.self, forKey: .contextThresholds)) ?? .keepingEveryNote
            limitThresholds = (try? c.decodeIfPresent(LimitThresholds.self, forKey: .limitThresholds))
                ?? LimitThresholds()
            popoverTab = (try? c.decodeIfPresent(Tool.self, forKey: .popoverTab)) ?? .claudeCode
            codexAutoSwitch = (try? c.decodeIfPresent(AutoSwitchPolicy.self, forKey: .codexAutoSwitch))
                ?? AutoSwitchPolicy()
            codexAutoSwitchRecord = try? c.decodeIfPresent(AutoSwitchRecord.self, forKey: .codexAutoSwitchRecord)
        }
    }
}

final class OldSettingsTests: XCTestCase {
    private func create() -> AppSettings {
        var settings = AppSettings(gatewayPort: 9000)
        settings.autoSwitch.isOn = true
        settings.autoSwitch.order = ["b", "c"]
        settings.pluginVersionToldAbout = "1.2.3"
        settings.autoSwitchRecord = .afterTheEnd(of: EndedLogin(hat: "a", title: "A"), to: "b", at: Date())

        for (id, tool) in [("a", Tool.claudeCode), ("c", .codex)] {
            settings.keepOn(
                .putOn(
                    id,
                    reading: Self.nearlySpent,
                    policy: settings.autoSwitch,
                    at: Date(timeIntervalSince1970: 1_800_000_000)
                ),
                on: tool
            )
        }

        return settings
    }

    private static let nearlySpent = UsageReading(
        session: UsageWindow(used: 92, limit: 100, resetsAt: Date(timeIntervalSince1970: 1_800_003_600)),
        weekly: nil
    )

    func testOlderVersionsReadTheFileWrittenAfterAnEnd() throws {
        let data = try JSONEncoder().encode(create())

        let old = try JSONDecoder().decode(Old.Release041.self, from: data)
        XCTAssertEqual(old.gatewayPort, 9000)
        XCTAssertEqual(old.autoSwitch.order, ["b", "c"])
        XCTAssertEqual(old.autoSwitchRecord?.to, "b")
        let later = try JSONDecoder().decode(Old.Commitcd480a6.self, from: data)
        XCTAssertEqual(later.pluginVersionToldAbout, "1.2.3")
        XCTAssertEqual(later.shared.autoSwitch.order, ["b", "c"])

        let again = try JSONDecoder().decode(AppSettings.self, from: data)
        XCTAssertEqual(again, create().withTheRecord(of: again))
        XCTAssertEqual(again.handWorn?.limits.filter(\.hasCrossed).map(\.limit), [.session])
        XCTAssertEqual(again.codexHandWorn?.hat, "c")
        XCTAssertEqual(again.autoSwitchRecord?.journalReason, "loginEnded")
        XCTAssertEqual(again.autoSwitchRecord?.offersToSwitchBack, false)
    }

    func testARecordOfANewerVersionDoesNotLoseTheSettings() throws {
        var file = try XCTUnwrap(
            JSONSerialization.jsonObject(with: JSONEncoder().encode(create())) as? [String: Any]
        )
        file["autoSwitchRecord"] = ["cause": "somethingNewer"]

        let read = try JSONDecoder().decode(AppSettings.self, from: JSONSerialization.data(withJSONObject: file))

        XCTAssertEqual(read.gatewayPort, 9000)
        XCTAssertNil(read.autoSwitchRecord)
    }
}

private extension AppSettings {
    func withTheRecord(of other: AppSettings) -> AppSettings {
        var settings = self
        settings.autoSwitchRecord = other.autoSwitchRecord

        return settings
    }
}
