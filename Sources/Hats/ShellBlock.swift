import Foundation

extension ShellEnvironment {
    static let probeTimeoutSeconds = 1

    static func block(baseURL: String, dialect: ShellDialect) -> String {
        let exports = [
            dialect.exportLine(baseURLName, baseURL),
            dialect.exportLine("_CLAUDE_CODE_ASSUME_FIRST_PARTY_BASE_URL", "1"),
            dialect.exportLine("CLAUDE_GATEWAY_ALLOW_LOOPBACK", "1"),
        ]
        let guarded = dialect.guarded(
            exports,
            byTheScript: GatewayCheckFile.getShellPath(),
            asking: baseURL
        )
        return ([openMarker] + guarded + [closeMarker]).joined(separator: "\n")
    }
}
