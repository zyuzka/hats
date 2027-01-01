import Foundation
import NIOHTTP1

enum CodexGatewayKey {
    static let start = "sk-"
    static let productClaim = "wif_product"
    static let apiProduct = "api"
    static let refusal = "this request carries an API key, and the gateway would spend the plan of the worn hat "
        + "instead. Nothing was sent. Remove the key, or turn off the Codex gateway in Hats, then retry."

    static func isCarried(by headers: HTTPHeaders) -> Bool {
        headers[canonicalForm: "authorization"].contains { value in
            value.split(whereSeparator: \.isWhitespace).contains { word in
                word.lowercased().hasPrefix(start) || isAKeyOfAServiceAccount(String(word))
            }
        }
    }

    private static func isAKeyOfAServiceAccount(_ token: String) -> Bool {
        let claims = CodexJWT.payload(token)?[CodexIdentity.authClaim] as? [String: Any]

        return claims?[productClaim] as? String == apiProduct
    }
}
