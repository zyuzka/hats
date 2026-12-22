import Foundation

struct SignInCommand: Equatable {
    let executable: String
    let arguments: [String]
    let environment: [String: String]

    static func of(
        executable: String,
        email: String?,
        browser: BrowserChoice?
    ) throws -> SignInCommand {
        var arguments = ["auth", "login"]
        if let email, !email.isEmpty {
            arguments.append("--email")
            arguments.append(email)
        }
        var environment = ClaudeCopy.createEnvironment(
            for: executable,
            from: ProcessInfo.processInfo.environment
        )
        if let wrapper = try browser?.wrapperScript() {
            environment["BROWSER"] = wrapper.path
        }

        return SignInCommand(executable: executable, arguments: arguments, environment: environment)
    }

    func createCopy(startedFrom path: String) -> SignInCommand {
        SignInCommand(
            executable: path,
            arguments: arguments,
            environment: ClaudeCopy.createEnvironment(for: path, from: environment)
        )
    }
}
