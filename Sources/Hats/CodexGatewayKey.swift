import Foundation
import NIOHTTP1

enum CodexGatewayKey {
    static let start = "sk-"
    static let refusal = "this request carries an API key, and the gateway would spend the plan of the worn hat "
        + "instead. Nothing was sent. Remove the key, or turn off the Codex gateway in Hats, then retry."

    static func isCarried(by headers: HTTPHeaders) -> Bool {
        headers[canonicalForm: "authorization"].contains { value in
            value.split(whereSeparator: \.isWhitespace).contains { $0.lowercased().hasPrefix(start) }
        }
    }
}
