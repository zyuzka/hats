import Foundation
import Security

struct OwnItemCalls {
    var remove: (String, String) throws -> Void = { try Keychain.delete(service: $0, account: $1) }
    var add: ([CFString: Any]) -> OSStatus = { item in
        Keychain.withoutInteraction { SecItemAdd(item as CFDictionary, nil) }
    }
    var readBack: (String, String) -> Keychain.OwnRead = { Keychain.readOwnItem(service: $0, account: $1) }
    var rename: (String, String, String) -> OSStatus = {
        Keychain.renameOwnItem(from: $0, to: $1, account: $2)
    }
    var update: (String, String, Data) -> OSStatus = {
        Keychain.updateOwnItem(service: $0, account: $1, data: $2)
    }
}

extension Keychain {
    static func createItem(
        named service: String,
        account: String,
        data: Data
    ) -> [CFString: Any] {
        [
            kSecClass: kSecClassGenericPassword,
            kSecAttrService: service,
            kSecAttrAccount: account,
            kSecAttrLabel: service,
            kSecValueData: data,
        ]
    }

    static func updateOwnItem(
        service: String,
        account: String,
        data: Data
    ) -> OSStatus {
        let query: [CFString: Any] = [
            kSecClass: kSecClassGenericPassword,
            kSecAttrService: service,
            kSecAttrAccount: account,
            kSecUseAuthenticationUI: kSecUseAuthenticationUIFail,
        ]

        return withoutInteraction { SecItemUpdate(query as CFDictionary, [kSecValueData: data] as CFDictionary) }
    }
}
