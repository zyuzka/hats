@testable import Hats

extension Keychain.Result {
    static func createForATest(status: Int32, stdout: String = "") -> Keychain.Result {
        Keychain.Result(
            status: status,
            stdout: stdout,
            stderr: ""
        )
    }
}
