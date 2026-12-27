import Foundation
import Security

enum StagedCopy: Equatable {
    case missing
    case present(Data?, isChecked: Bool)
}

struct OwnItems {
    var read: (String) -> Keychain.OwnRead
    var readCopy: (String) -> StagedCopy
    var add: (String, Data) -> OSStatus
    var update: (String, Data) -> OSStatus
    var markChecked: (String) -> OSStatus
    var remove: (String) throws -> Void
    var askSecurity: (String) throws -> Data?
    var rename: (String, String) -> OSStatus

    static func real(account: String, silence: KeychainSilence) -> OwnItems {
        OwnItems(
            read: { Keychain.readOwnItem(service: $0, account: account) },
            readCopy: { Keychain.readCopy(service: $0, account: account) },
            add: { service, data in
                Keychain.addOwnItem(
                    service: service,
                    account: account,
                    data: data
                )
            },
            update: { service, data in
                Keychain.updateOwnItem(
                    service: service,
                    account: account,
                    changes: [kSecValueData: data]
                )
            },
            markChecked: { service in
                Keychain.updateOwnItem(
                    service: service,
                    account: account,
                    changes: [kSecAttrComment: Keychain.checkedMark]
                )
            },
            remove: { service in
                try Keychain.deleteItem(
                    service: service,
                    account: account,
                    during: .cleanUp,
                    silence: silence
                )
            },
            askSecurity: { service in
                try Keychain.findValue(
                    service: service,
                    account: account,
                    find: { Keychain.run($0) },
                    silence: silence
                )
            },
            rename: { staging, service in
                Keychain.updateOwnItem(
                    service: staging,
                    account: account,
                    changes: createRename(to: service)
                )
            }
        )
    }

    private static func createRename(to service: String) -> [CFString: Any] {
        [
            kSecAttrService: service,
            kSecAttrLabel: service,
            kSecAttrComment: "",
        ]
    }
}
