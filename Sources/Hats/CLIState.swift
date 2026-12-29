import CryptoKit
import Foundation

struct CLIIdentity: Codable {
    let oauthAccount: [String: AnyCodableValue]
    let userID: String?

    var email: String? {
        if case .string(let value)? = oauthAccount["emailAddress"] { return value }
        return nil
    }

    func matches(_ address: String) -> Bool {
        guard let email else { return false }
        return Account.sameAddress(email, address)
    }
}

enum AnyCodableValue: Codable {
    case string(String)
    case number(Double)
    case bool(Bool)
    case object([String: AnyCodableValue])
    case array([AnyCodableValue])
    case null

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if container.decodeNil() {
            self = .null
        } else if let value = try? container.decode(Bool.self) {
            self = .bool(value)
        } else if let value = try? container.decode(Double.self) {
            self = .number(value)
        } else if let value = try? container.decode(String.self) {
            self = .string(value)
        } else if let value = try? container.decode([String: AnyCodableValue].self) {
            self = .object(value)
        } else if let value = try? container.decode([AnyCodableValue].self) {
            self = .array(value)
        } else {
            self = .null
        }
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .string(let value): try container.encode(value)
        case .number(let value): try container.encode(value)
        case .bool(let value): try container.encode(value)
        case .object(let value): try container.encode(value)
        case .array(let value): try container.encode(value)
        case .null: try container.encodeNil()
        }
    }
}

enum CLIState {
    static let configDirVariable = "CLAUDE_CONFIG_DIR"

    static func configDir(environment: [String: String],
                          home: String) -> URL {
        let named = environment[configDirVariable] ?? ""
        if named.hasPrefix("/") {
            return URL(fileURLWithPath: named).standardizedFileURL
        }
        return URL(fileURLWithPath: home).appendingPathComponent(".claude")
    }

    static let customOAuthVariable = "CLAUDE_CODE_CUSTOM_OAUTH_URL"

    static func namedFileDirectory(environment: [String: String],
                                   home: String) -> URL {
        let named = environment[configDirVariable] ?? ""
        if named.hasPrefix("/") {
            return URL(fileURLWithPath: named).standardizedFileURL
        }
        return URL(fileURLWithPath: home)
    }

    static let secureStorageDirVariable = "CLAUDE_SECURESTORAGE_CONFIG_DIR"

    static func oauthSuffix(environment: [String: String]) -> String {
        let custom = environment[customOAuthVariable]?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return custom.isEmpty ? "" : "-custom-oauth"
    }

    static func namedFile(environment: [String: String]) -> String {
        ".claude\(oauthSuffix(environment: environment)).json"
    }

    static func credentialHashSuffix(environment: [String: String]) -> String {
        let hashed: String
        if let secureStorage = environment[secureStorageDirVariable] {
            if secureStorage.isEmpty { return "" }
            hashed = secureStorage
        } else {
            let configured = environment[configDirVariable] ?? ""
            guard configured.hasPrefix("/") else { return "" }
            hashed = configured
        }
        let digest = SHA256.hash(data: Data(hashed.precomposedStringWithCanonicalMapping.utf8))
        let hex = digest.map { String(format: "%02x", $0) }.joined()
        return "-\(hex.prefix(8))"
    }

    static func credentialService(environment: [String: String]) -> String {
        "Claude Code"
            + oauthSuffix(environment: environment)
            + "-credentials"
            + credentialHashSuffix(environment: environment)
    }

    static func stateFilesInOrder(environment: [String: String],
                                  home: String) -> [URL] {
        [
            configDir(environment: environment, home: home)
                .appendingPathComponent(".config.json"),
            namedFileDirectory(environment: environment, home: home)
                .appendingPathComponent(namedFile(environment: environment)),
        ]
    }

    static func stateFile(environment: [String: String],
                          home: String,
                          exists: (URL) -> Bool) -> CLIStateFile {
        let inOrder = stateFilesInOrder(environment: environment, home: home)
        guard let read = inOrder.first(where: exists) else { return .missing(inOrder) }
        return .resolved(read)
    }

    static let configKeys: Set<String> = [configDirVariable, customOAuthVariable, secureStorageDirVariable]

    static func configuration(from environment: [String: String]) -> [String: String] {
        var kept: [String: String] = [:]
        for key in configKeys {
            let value = environment[key]?
                .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            if !value.isEmpty { kept[key] = key == configDirVariable ? environment[key] : value }
        }
        if let secureStorage = environment[secureStorageDirVariable], !secureStorage.isEmpty {
            kept[secureStorageDirVariable] = secureStorage
        }
        let isHashedByTheFolder = kept[configDirVariable]?.hasPrefix("/") ?? false
        if isHashedByTheFolder, environment[secureStorageDirVariable] != nil, kept[secureStorageDirVariable] == nil {
            kept[secureStorageDirVariable] = ""
        }
        return kept
    }

    static func configurations(
        of pids: [Int32],
        trusting isTrusted: (Int32) -> Bool?,
        reading: (Int32) -> ProcessEnvironmentRead
    ) -> [[String: String]]? {
        var distinct: [[String: String]] = []
        for pid in pids {
            guard let trusted = isTrusted(pid) else { return nil }
            guard trusted else { continue }
            switch reading(pid) {
            case .processGone:
                continue
            case .unreadable:
                return nil
            case .read(let environment):
                let kept = configuration(from: environment)
                if !distinct.contains(kept) { distinct.append(kept) }
            }
        }
        return distinct
    }

    static func configurationInForce(
        liveConfigurations: [[String: String]],
        own: [String: String]
    ) -> (configuration: [String: String], source: ConfigEnvironmentSource)? {
        if liveConfigurations.count > 1 { return nil }
        if let only = liveConfigurations.first { return (only, .liveCLI) }
        return (configuration(from: own), .ourOwn)
    }

    static func getOwnConfiguration(world: SystemWorld) -> CLIConfiguration {
        CLIConfiguration(
            variables: configuration(from: world.ownEnvironment()),
            source: .ourOwn,
            home: world.home()
        )
    }

    static var configurationTTL: TimeInterval = 30

    private static let remembered = RememberedCLIConfigurations()

    static func forgetTheCLIConfiguration() {
        remembered.forget()
    }

    static func swept(_ sessions: [Session]?, world: SystemWorld = .real) -> [[String: String]]? {
        guard let sessions else { return nil }
        guard let found = findConfigurations(of: sessions.filter { choosesTheFolder($0, world: world) }, world: world)
        else { return nil }
        remembered.keep(found)
        return found
    }

    private static func choosesTheFolder(_ session: Session, world: SystemWorld) -> Bool {
        !session.isServiceCommand && !world.isStartedByHats(session.pid)
    }

    private static func findConfigurations(of sessions: [Session], world: SystemWorld) -> [[String: String]]? {
        configurations(
            of: sessions.map(\.pid),
            trusting: world.isTheRealCLI,
            reading: { world.processEnvironment($0, configKeys) }
        )
    }

    private static func sweptNow(
        world: SystemWorld = .real,
        within budget: TimeInterval = ProcessTable.budget
    ) -> [[String: String]]? {
        swept(
            SessionDiscovery.everySessionThatHoldsAPort(
                readingTheProcessTable: { world.processTable($0, budget) },
                readingTheEnvironment: world.processEnvironment,
                readingTheArguments: world.processArguments
            ),
            world: world
        )
    }

    private static func sweptRecently(world: SystemWorld) -> [[String: String]]? {
        swept(
            SessionDiscovery.everySessionSeenRecently {
                SessionDiscovery.everySessionThatHoldsAPort(
                    readingTheProcessTable: { world.processTable($0, SessionDiscovery.readerBudget) },
                    readingTheEnvironment: world.processEnvironment,
                    readingTheArguments: world.processArguments
                )
            },
            world: world
        )
    }

    static func configurationNow(
        world: SystemWorld = .real,
        within budget: TimeInterval = ProcessTable.budget
    ) throws -> CLIConfiguration {
        try configuration(liveConfigurations: sweptNow(world: world, within: budget),
                          own: world.ownEnvironment(),
                          home: world.home())
    }

    static func configurationRemembered(world: SystemWorld) throws -> CLIConfiguration {
        try configuration(
            liveConfigurations: remembered.value(within: .seconds(configurationTTL)) ?? sweptRecently(world: world),
            own: world.ownEnvironment(),
            home: world.home()
        )
    }

    static func findCredentialServices(world: SystemWorld) -> [String]? {
        let everyProcess = SessionDiscovery.everySessionThatHoldsAPort(
            readingTheProcessTable: { world.processTable($0, ProcessTable.budget) },
            readingTheEnvironment: world.processEnvironment,
            readingTheArguments: world.processArguments
        )
        let others = everyProcess?.filter { !choosesTheFolder($0, world: world) }
        guard let chosen = swept(everyProcess, world: world),
              let alsoInUse = others.flatMap({ findConfigurations(of: $0, world: world) }) else { return nil }
        let inUse = chosen + alsoInUse + [configuration(from: world.ownEnvironment())]

        return Set(inUse.map { credentialService(environment: $0) }).sorted()
    }

    private static func getDisagreement(_ configurations: [[String: String]], home: String) -> CLIStateError {
        let homes = configurations.map { configDir(environment: $0, home: home).path }.sorted()
        let items = Set(configurations.map { credentialService(environment: $0) })
        guard let shared = homes.first, Set(homes).count == 1, items.count > 1 else { return .liveCLIsDisagree(homes) }

        return .liveCLIsKeepLoginsApart(shared)
    }

    static func configuration(liveConfigurations: [[String: String]]?,
                              own: [String: String],
                              home: String) throws -> CLIConfiguration {
        guard let liveConfigurations else { throw CLIStateError.liveSessionsUnreadable }
        guard let inForce = configurationInForce(liveConfigurations: liveConfigurations, own: own)
        else {
            throw getDisagreement(liveConfigurations, home: home)
        }
        return CLIConfiguration(variables: inForce.configuration,
                                source: inForce.source,
                                home: home)
    }

    static func readNames(at url: URL) -> [String]? {
        guard let data = try? Data(contentsOf: url),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        guard let account = root["oauthAccount"], !(account is NSNull) else { return [] }

        return ((account as? [String: Any])?["emailAddress"] as? String).map { [$0] }
    }

    static func readIdentity(at url: URL) -> CLIIdentity? {
        guard let data = try? Data(contentsOf: url),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let account = root["oauthAccount"] as? [String: Any],
              let accountData = try? JSONSerialization.data(withJSONObject: account),
              let decoded = try? JSONDecoder().decode([String: AnyCodableValue].self, from: accountData)
        else { return nil }

        return CLIIdentity(oauthAccount: decoded, userID: root["userID"] as? String)
    }

    static let accountScopedCacheKeys = [
        "cachedUsageUtilization",
        "cachedExtraUsageDisabledReason",
        "claudeMaxTier",
        "hasAvailableSubscription",
        "hasAvailableMaxSubscription",
        "recommendedSubscription",
        "orgModelDefaultCache",
        "penguinModeOrgEnabled",
        "modelAccessCache",
        "isQualifiedForDataSharing",
        "additionalModelCostsCache",
        "additionalModelOptionsCache",
        "hasOpusPlanDefault",
        "claudeCodeFirstTokenDate",
        "claudeAiMcpEverConnected",
        "subscriptionNoticeCount",
        "maxSubscriptionNoticeCount",
        "subscriptionUpsellShownCount",
    ]

    static func writeIdentity(_ identity: CLIIdentity, to url: URL) throws {
        let target = url.resolvingSymlinksInPath()
        let data = try Data(contentsOf: target)
        guard var root = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw CLIStateError.unreadable(target.path)
        }

        let accountData = try JSONEncoder().encode(identity.oauthAccount)
        guard let account = try JSONSerialization.jsonObject(with: accountData) as? [String: Any] else {
            throw CLIStateError.unreadable(target.path)
        }
        root["oauthAccount"] = account
        if let userID = identity.userID {
            root["userID"] = userID
        } else {
            root.removeValue(forKey: "userID")
        }
        for key in accountScopedCacheKeys { root.removeValue(forKey: key) }

        let updated = try JSONSerialization.data(withJSONObject: root, options: [])
        let temp = target.appendingPathExtension("hats-tmp")
        try updated.write(to: temp)
        _ = try FileManager.default.replaceItemAt(target, withItemAt: temp)
    }
}

typealias RememberedCLIConfigurations = RememberedFor<[[String: String]]>

enum ConfigEnvironmentSource: Equatable {
    case liveCLI
    case ourOwn

    var journalName: String {
        switch self {
        case .liveCLI: return "fromTheCLI"
        case .ourOwn: return "fromOurOwn"
        }
    }
}

struct CLIConfiguration: Equatable {
    let variables: [String: String]
    let source: ConfigEnvironmentSource
    let home: String

    var credentialService: String {
        CLIState.credentialService(environment: variables)
    }

    func hasTheSettings(of other: CLIConfiguration) -> Bool { variables == other.variables && home == other.home }

    func getEnvironment(replacingIn own: [String: String]) -> [String: String] {
        var environment = own
        if source == .liveCLI {
            environment = own
                .filter { !CLIState.configKeys.contains($0.key) }
                .merging(variables) { _, session in session }
        }
        let folder = variables[CLIState.configDirVariable] ?? ""
        if !folder.hasPrefix("/") { environment.removeValue(forKey: CLIState.configDirVariable) }

        return environment
    }

    func stateFile(exists: (URL) -> Bool = { FileManager.default.fileExists(atPath: $0.path) })
    -> CLIStateReading {
        CLIStateReading(
            file: CLIState.stateFile(environment: variables, home: home, exists: exists),
            source: source
        )
    }
}

struct CLIStateReading: Equatable {
    let file: CLIStateFile
    let source: ConfigEnvironmentSource

    var url: URL? { file.url }

    func require() throws -> URL { try file.require() }

    var journalName: String { "\(file.journalName)/\(source.journalName)" }
}

enum CLIStateFile: Equatable {
    case resolved(URL)
    case missing([URL])
    case disagreeing([String])

    var url: URL? {
        guard case .resolved(let url) = self else { return nil }
        return url
    }

    var journalName: String {
        switch self {
        case .resolved: return "resolved"
        case .missing: return "missing"
        case .disagreeing: return "disagreeing"
        }
    }

    func require() throws -> URL {
        switch self {
        case .resolved(let url):
            return url
        case .missing(let candidates):
            throw CLIStateError.stateFileNotFound(candidates.map(\.path))
        case .disagreeing(let homes):
            throw CLIStateError.liveCLIsDisagree(homes)
        }
    }
}

enum CLIStateError: LocalizedError {
    case unreadable(String)
    case stateFileNotFound([String])
    case liveCLIsDisagree([String])
    case liveCLIsKeepLoginsApart(String)
    case liveSessionsUnreadable
    case noIdentityStored(String)

    var errorDescription: String? {
        switch self {
        case .unreadable(let path):
            return "\(path) could not be read as JSON"
        case .stateFileNotFound(let candidates):
            return "the CLI's account file was not found, so there is nothing to write the "
                + "identity into. Looked for: \(candidates.joined(separator: ", ")). "
                + "If \(CLIState.configDirVariable) names the configuration home, it has to "
                + "be set in "
                + "the shell this app was started from."
        case .liveCLIsKeepLoginsApart(let shared):
            return "the Claude Code sessions running now share the configuration home "
                + "\(shared) but keep their logins in different keychain items, so no single "
                + "item is the right one to write. Quit the sessions whose Claude Code variables differ "
                + "from the ones you work with, then try again."
        case .liveCLIsDisagree(let homes):
            return "the Claude Code sessions running now do not read the same account file — their "
                + "configuration homes are \(homes.joined(separator: ", ")) — so no single file is "
                + "the right one to write. Quit the sessions that do not belong to the "
                + "\(CLIState.configDirVariable) you work with, then try again."
        case .liveSessionsUnreadable:
            return "the list of Claude Code sessions running now could not be read, so there is no "
                + "way to tell which account file they read — and switching against the wrong one "
                + "would leave a running session on the previous account. Try again in a moment; if "
                + "it keeps failing, the operations log carries the reason under processTable."
        case .noIdentityStored(let label):
            return "\(label) has credentials but no stored account identity — log in as it once "
                + "more so both halves get captured together."
        }
    }
}
