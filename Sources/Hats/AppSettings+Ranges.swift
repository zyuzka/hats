import Foundation

extension AppSettings {
    static let portRange = 1024...65535
    static let settleRange = 0...600

    static func isAUsablePort(_ port: Int) -> Bool {
        portRange.contains(port)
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
