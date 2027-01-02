import Foundation

struct SystemWorld {
    var processTable: ([String], TimeInterval) -> String?
    var processEnvironment: (Int32, Set<String>?) -> ProcessEnvironmentRead
    var processArguments: (Int32) -> [String]?
    var isTheRealCLI: (Int32) -> Bool?
    var isStartedByHats: (Int32) -> Bool
    var cliStatus: (_ using: CLIConfiguration) -> CLI.Status?
    var currentCopy: () -> ClaudeCopy?
    var noteASignIn: () -> Void
    var copyForSignIn: (_ tried: [SkippedCopy]) throws -> ClaudeCopy
    var ownEnvironment: () -> [String: String]
    var home: () -> String

    static let real = SystemWorld(
        processTable: { ProcessTable.read($0, within: $1) },
        processEnvironment: { ProcessEnvironment.read(pid: $0, keeping: $1) },
        processArguments: { ProcessEnvironment.findArguments(of: $0) },
        isTheRealCLI: { TrustedCLI.isTheRealCLI(pid: $0) },
        isStartedByHats: { ProcessParents.isDescendant($0, of: getpid()) },
        cliStatus: { CLI.findStatus(from: .real, using: $0) },
        currentCopy: { ClaudeCopies.real.current },
        noteASignIn: { ClaudeCopies.real.forgetTheFailure() },
        copyForSignIn: { try ClaudeCopies.real.findForSignIn(after: $0) },
        ownEnvironment: { ProcessInfo.processInfo.environment },
        home: { NSHomeDirectory() }
    )
}
