import Foundation
import NIOCore

struct GatewayLiveCredential {
    static let answerLimit = TimeAmount.seconds(2)

    let read: () -> String?
    var limit = answerLimit

    static func readFromKeychain() -> String? {
        guard let configuration = try? CLIState.configurationRemembered(world: .real),
              let login = try? KeychainWorld.real(osAccount: NSUserName()).read(configuration.credentialService) else { return nil }

        return findFingerprint(in: login)
    }

    static func findFingerprint(in login: Data) -> String? {
        CredentialPayload(raw: login).accessToken.map(GatewayCredential.fingerprint)
    }

    func find(on loop: EventLoop, then use: @escaping (String?) -> Void) {
        var waiting: ((String?) -> Void)? = use
        let answer = { (found: String?) in
            let first = waiting
            waiting = nil
            first?(found)
        }
        let late = loop.scheduleTask(in: limit) { answer(nil) }
        DispatchQueue.global(qos: .userInitiated).async { [read] in
            let found = read()
            loop.execute {
                late.cancel()
                answer(found)
            }
        }
    }
}
