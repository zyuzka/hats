import Foundation

extension Keychain {
    static func finishTheReplacement(
        service: String,
        account: String,
        readOwn: (String, String) -> OwnRead,
        remove: (String, String) throws -> Void,
        rename: (String, String, String) -> OSStatus
    ) throws {
        let staging = stagingName(for: service)
        if readOwn(service, account) != .missing {
            do { try remove(service, account) } catch {
                guard readOwn(service, account) == .missing else { throw error }
            }
        }
        let renamed = rename(
            staging,
            service,
            account
        )
        guard renamed == errSecSuccess else {
            throw KeychainError(
                operation: "write \(service)",
                detail: "renaming the leftover \(staging) back failed: \(message(for: renamed)); "
                    + "the value is kept under \(staging)"
            )
        }
    }

    static func finishAfterARead(_ service: String, _ finish: () throws -> Void) {
        do { try finish() } catch {
            Journal.log("keychain.replacementNotFinished", ["reason": error.localizedDescription, "slot": service])
        }
    }
}
