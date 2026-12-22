import Foundation

struct SystemWorld {
    var processTable: ([String], TimeInterval) -> String?
    var processEnvironment: (Int32, Set<String>?) -> ProcessEnvironmentRead
    var isTheRealCLI: (Int32) -> Bool?
    var cliStatus: () -> CLI.Status?
    var copyForSignIn: (_ tried: [SkippedCopy]) throws -> ClaudeCopy
    var ownEnvironment: () -> [String: String]
    var home: () -> String

    static let real = SystemWorld(
        processTable: { ProcessTable.read($0, within: $1) },
        processEnvironment: { ProcessEnvironment.read(pid: $0, keeping: $1) },
        isTheRealCLI: { TrustedCLI.isTheRealCLI(pid: $0) },
        cliStatus: { CLI.status() },
        copyForSignIn: { try ClaudeCopies.real.findForSignIn(after: $0) },
        ownEnvironment: { ProcessInfo.processInfo.environment },
        home: { NSHomeDirectory() }
    )
}
