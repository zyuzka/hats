import CryptoKit
import Foundation

struct GatewayCheck {
    static let ofThisLaunch = GatewayCheck(key: CodexGatewayPaths.newSecret())
    static let noncePattern = "\\A[0-9a-f]{32}\\z"

    let key: String

    static func findNonce(in path: String) -> String? {
        guard path.hasPrefix(GatewayPaths.probe) else { return nil }
        let nonce = String(path.dropFirst(GatewayPaths.probe.count))

        return nonce.range(of: noncePattern, options: .regularExpression) == nil ? nil : nonce
    }

    func getAnswer(to nonce: String, port: Int) -> String {
        SHA256.hash(data: Data("\(key):\(port):\(nonce)".utf8))
            .map { String(format: "%02x", $0) }
            .joined()
    }

    var script: String {
        """
        key=\(key)
        nonce=$(/usr/bin/od -An -N16 -tx1 /dev/urandom | /usr/bin/tr -d ' \\n')
        want=$(printf '%s:%s:%s' "$key" "${1##*:}" "$nonce" | /usr/bin/openssl dgst -sha256)
        want=${want##* }
        got=$(/usr/bin/curl -q -sf --noproxy '*' -m \(ShellEnvironment.probeTimeoutSeconds) "$1\(GatewayPaths.probe)$nonce" | /usr/bin/head -c 65)
        [ "${#nonce}" -eq 32 ] && [ "${#want}" -eq 64 ] && [ "$got" = "$want" ]

        """
    }
}
