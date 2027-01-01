import Foundation

enum ForeignProfileResolution: String, Codable, Equatable {
    case undecided
    case keepMine
}

enum UsageDisplay: String, Codable, Equatable, CaseIterable {
    case percent
    case bars

    var title: String {
        switch self {
        case .percent: return "Percent"
        case .bars: return "Bars"
        }
    }
}

struct AppSettings: Codable, Equatable {
    var gatewayPort = 8787
    var isGatewayEnabled = true
    var autoSwitch = AutoSwitchPolicy()
    var autoSwitchRecord: AutoSwitchRecord?
    var foreignProfileResolution = ForeignProfileResolution.undecided
    var gatewaySettleSeconds = Int(GatewayRefusal.defaultSettle)
    var showsHatNameInTheMenuBar = true
    var blinksTheCursorInTheMenuBar = true
    var pluginVersionToldAbout: String?
    var contextThresholds = ContextThresholds()
    var limitThresholds = LimitThresholds()
    var usageDisplay = UsageDisplay.percent
    var codexGatewayPort = CodexGatewayPaths.defaultPort
    var isCodexGatewayEnabled: Bool?
    var codexGatewaySecret: String?
    var keepsSessionsOnAccountChange = false
    var codexConfigCreatedByHats = false
    var hasToldToRestartCodexWindows = false
    var hasCodexHats = false
    var popoverTab = Tool.claudeCode
    var codexAutoSwitch = AutoSwitchPolicy()
    var codexAutoSwitchRecord: AutoSwitchRecord?
    var continuesCodexAfterCompaction = true
    var codexPluginVersionToldAbout: String?
    var codexContextWindow = CodexCompactLimit.defaultWindow
    var wornLogin: WornLogin?
    var toldLoginEnds: ToldLoginEnds?
    var handWorn: HandWornHat?
    var codexHandWorn: HandWornHat?
    var codexAllowedPairs = CodexAllowedPairs()

    init(gatewayPort: Int = 8787) {
        self.gatewayPort = gatewayPort
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let port = try c.decodeIfPresent(Int.self, forKey: .gatewayPort) ?? 8787
        gatewayPort = Self.isAUsablePort(port) ? port : 8787
        isGatewayEnabled = try c.decodeIfPresent(Bool.self, forKey: .isGatewayEnabled) ?? true
        autoSwitch = try c.decodeIfPresent(AutoSwitchPolicy.self, forKey: .autoSwitch) ?? AutoSwitchPolicy()
        autoSwitchRecord = try? c.decodeIfPresent(AutoSwitchRecord.self, forKey: .autoSwitchRecord)
        let resolution = try c.decodeIfPresent(ForeignProfileResolution.self, forKey: .foreignProfileResolution)
        foreignProfileResolution = resolution ?? .undecided
        let settle = try c.decodeIfPresent(Int.self, forKey: .gatewaySettleSeconds)
            ?? Int(GatewayRefusal.defaultSettle)
        gatewaySettleSeconds = Self.isAUsableSettle(settle) ? settle : Int(GatewayRefusal.defaultSettle)
        showsHatNameInTheMenuBar = try c.decodeIfPresent(Bool.self, forKey: .showsHatNameInTheMenuBar) ?? true
        blinksTheCursorInTheMenuBar =
            try c.decodeIfPresent(Bool.self, forKey: .blinksTheCursorInTheMenuBar) ?? true
        pluginVersionToldAbout = try c.decodeIfPresent(String.self, forKey: .pluginVersionToldAbout)
        contextThresholds = try Self.findContextThresholds(from: decoder)
        limitThresholds = (try? c.decodeIfPresent(LimitThresholds.self, forKey: .limitThresholds))
            ?? LimitThresholds()
        usageDisplay = (try? c.decodeIfPresent(UsageDisplay.self, forKey: .usageDisplay)) ?? .percent
        popoverTab = (try? c.decodeIfPresent(Tool.self, forKey: .popoverTab)) ?? .claudeCode
        keepsSessionsOnAccountChange =
            (try? c.decodeIfPresent(Bool.self, forKey: .keepsSessionsOnAccountChange)) ?? false
        wornLogin = try? c.decodeIfPresent(WornLogin.self, forKey: .wornLogin)
        toldLoginEnds = try? c.decodeIfPresent(ToldLoginEnds.self, forKey: .toldLoginEnds)
        handWorn = try? c.decodeIfPresent(HandWornHat.self, forKey: .handWorn)
        codexHandWorn = try? c.decodeIfPresent(HandWornHat.self, forKey: .codexHandWorn)
        try decodeTheCodexGateway(from: decoder)
    }

    private mutating func decodeTheCodexGateway(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let port = try? c.decodeIfPresent(Int.self, forKey: .codexGatewayPort)
        codexGatewayPort = port.flatMap { Self.isAUsablePort($0) ? $0 : nil } ?? CodexGatewayPaths.defaultPort
        isCodexGatewayEnabled = try? c.decodeIfPresent(Bool.self, forKey: .isCodexGatewayEnabled)
        let secret = try? c.decodeIfPresent(String.self, forKey: .codexGatewaySecret)
        codexGatewaySecret = secret.flatMap { CodexGatewayPaths.isAUsableSecret($0) ? $0 : nil }
        codexConfigCreatedByHats = (try? c.decodeIfPresent(Bool.self, forKey: .codexConfigCreatedByHats)) ?? false
        let told = try? c.decodeIfPresent(Bool.self, forKey: .hasToldToRestartCodexWindows)
        hasToldToRestartCodexWindows = told ?? false
        hasCodexHats = (try? c.decodeIfPresent(Bool.self, forKey: .hasCodexHats)) ?? false
        codexAutoSwitch = (try? c.decodeIfPresent(AutoSwitchPolicy.self, forKey: .codexAutoSwitch))
            ?? AutoSwitchPolicy()
        codexAutoSwitchRecord = try? c.decodeIfPresent(AutoSwitchRecord.self, forKey: .codexAutoSwitchRecord)
        continuesCodexAfterCompaction =
            (try? c.decodeIfPresent(Bool.self, forKey: .continuesCodexAfterCompaction)) ?? true
        codexPluginVersionToldAbout = try? c.decodeIfPresent(String.self, forKey: .codexPluginVersionToldAbout)
        let window = try? c.decodeIfPresent(Int.self, forKey: .codexContextWindow)
        codexContextWindow = window.flatMap { Self.isAUsableCodexWindow($0) ? $0 : nil }
            ?? CodexCompactLimit.defaultWindow
        codexAllowedPairs = (try? c.decodeIfPresent(CodexAllowedPairs.self, forKey: .codexAllowedPairs))
            ?? CodexAllowedPairs()
    }

    private static func findContextThresholds(from decoder: Decoder) throws -> ContextThresholds {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        guard c.contains(.contextThresholds) else { return ContextThresholds() }

        return (try? c.decode(ContextThresholds.self, forKey: .contextThresholds)) ?? .keepingEveryNote
    }

    static var defaultURL: URL {
        StateDirectory.url.appendingPathComponent("settings.json")
    }

    static func loaded(from url: URL = defaultURL) -> AppSettings {
        do {
            return try JSONDecoder().decode(AppSettings.self, from: Data(contentsOf: url))
        } catch CocoaError.fileReadNoSuchFile {
            return AppSettings()
        } catch {
            Journal.log("settings.unreadable", ["reason": error.localizedDescription])
            return .keepingEveryNote
        }
    }

    func save(to url: URL = AppSettings.defaultURL) throws {
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(self).write(to: url, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }
}
