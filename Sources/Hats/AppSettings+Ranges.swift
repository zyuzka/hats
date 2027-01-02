import Foundation

extension AppSettings {
    static let portRange = 1024...65535
    static let settleRange = 0...600

    static func isAUsablePort(_ port: Int) -> Bool {
        portRange.contains(port)
    }

    var codexPort: Int { codexGatewayPort ?? CodexGatewayPaths.getDefaultPort(besides: gatewayPort) }

    func isAUsableClaudePort(_ port: Int) -> Bool {
        Self.isAUsablePort(port) && port != codexGatewayPort
    }

    func isAUsableCodexPort(_ port: Int) -> Bool {
        Self.isAUsablePort(port) && port != gatewayPort
    }

    static func isAUsableCodexWindow(_ window: Int) -> Bool {
        CodexCompactLimit.windowRange.contains(window)
    }

    static func isAUsableSettle(_ seconds: Int) -> Bool {
        settleRange.contains(seconds)
    }

    static func isBelowTheDefaultSettle(_ seconds: Int) -> Bool {
        seconds < Int(GatewayRefusal.defaultSettle)
    }
}
