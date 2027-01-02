import Foundation
import NIOCore

struct GatewayLiveCredential {
    static let answerLimit = TimeAmount.seconds(2)
    private static let queue = DispatchQueue(label: "hats.gateway.live-credential", qos: .userInitiated)

    let read: () -> String?
    var limit = answerLimit

    static func readFromKeychain() -> String? {
        let keychain = KeychainWorld.real(osAccount: NSUserName())
        guard let configuration = try? CLIState.configurationRemembered(world: .real),
              let login = try? keychain.read(configuration.credentialService) else { return nil }

        return findFingerprint(in: login)
    }

    static func findFingerprint(in login: Data) -> String? {
        CredentialPayload(raw: login).accessToken.map(GatewayCredential.fingerprint)
    }

    func find(on loop: EventLoop, then use: @escaping (String?) -> Void) {
        let question = Question(use)
        let late = loop.scheduleTask(in: limit) { question.answer(nil) }
        Self.queue.async { [read] in
            guard question.isOpen else { return }
            let found = read()
            loop.execute {
                late.cancel()
                question.answer(found)
            }
        }
    }

    private final class Question: @unchecked Sendable {
        private let lock = NSLock()
        private var use: ((String?) -> Void)?

        init(_ use: @escaping (String?) -> Void) { self.use = use }

        var isOpen: Bool { lock.withLock { use != nil } }

        func answer(_ found: String?) {
            let waiting = lock.withLock {
                defer { use = nil }
                return use
            }
            waiting?(found)
        }
    }
}
