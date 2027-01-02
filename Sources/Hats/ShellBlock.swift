import Foundation

extension ShellEnvironment {
    static let probeTimeoutSeconds = 1

    static let accountDialogName = "CLAUDE_CODE_DISABLE_ACCOUNT_DIALOG"

    static func block(baseURL: String, dialect: ShellDialect) -> String {
        let exports = [
            dialect.exportLine(baseURLName, baseURL),
            dialect.exportLine("_CLAUDE_CODE_ASSUME_FIRST_PARTY_BASE_URL", "1"),
            dialect.exportLine("CLAUDE_GATEWAY_ALLOW_LOOPBACK", "1"),
        ]
        let keeping = dialect.guarded(
            [
                dialect.exportLine(accountDialogName, "1"),
            ],
            byTheScript: GatewayCheckFile.getShellPath(),
            asking: GatewayCheck.keepQuestion
        )
        let guarded = dialect.guarded(
            exports + keeping,
            byTheScript: GatewayCheckFile.getShellPath(),
            asking: baseURL
        )
        return ([openMarker] + guarded + [closeMarker]).joined(separator: "\n")
    }
}
