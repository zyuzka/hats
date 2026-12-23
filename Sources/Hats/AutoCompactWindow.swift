import Foundation

enum AutoCompactWindowCheck: Equatable {
    case enough
    case small(models: [String])
    case unreadable(file: String, reason: String)
}

struct AutoCompactSettingsFile: Equatable {
    let path: String
    let read: PluginFileRead
}

enum AutoCompactWindow {
    static let needed = 1_000_000
    static let variable = "CLAUDE_CODE_AUTO_COMPACT_WINDOW"
    static let usableFloor = 100_000
    static let key = "autoCompactWindow"
    static let enabledKey = "autoCompactEnabled"
    static let envKey = "env"
    static let modelsKey = "modelSettings"
    static let managedFolder = "/Library/Application Support/ClaudeCode"
    static let managedFile = managedFolder + "/managed-settings.json"
    static let managedDropIns = managedFolder + "/managed-settings.d"

    static func check(
        environment: [String: String],
        managed: [AutoCompactSettingsFile],
        user: AutoCompactSettingsFile,
        sessionModels: Set<String>
    ) -> AutoCompactWindowCheck {
        var windows = AutoCompactWindows()
        var managedWindows = AutoCompactWindows()
        let userWindows: AutoCompactWindows
        for file in managed {
            switch findWindows(in: file) {
            case .failure(let refusal):
                return refusal.check
            case .success(let found):
                managedWindows.takeAll(from: found)
            }
        }
        windows.takeMissing(from: managedWindows)
        switch findWindows(in: user) {
        case .failure(let refusal):
            return refusal.check
        case .success(let found):
            userWindows = found
            windows.takeMissing(from: found)
        }
        if let tokens = findUsableVariable(environment[variable]) {
            windows.variable = tokens
        }

        return windows.getCheck(
            layers: [
                managedWindows,
                userWindows,
            ],
            sessionModels: sessionModels
        )
    }

    static func findUsableVariable(_ value: Any?) -> Int? {
        guard let tokens = value.flatMap(parseTokens), tokens >= usableFloor else { return nil }

        return tokens
    }

    static func parseTokens(_ value: Any) -> Int? {
        if let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID() {
            return Int(exactly: number.doubleValue.rounded(.down))
        }
        guard let text = value as? String else { return nil }
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        if trimmed.lowercased() == "auto" { return 0 }
        let scales: [Character: Double] = ["k": 1_000, "K": 1_000, "m": 1_000_000, "M": 1_000_000]
        guard let last = trimmed.last else { return nil }
        let scale = scales[last] ?? 1
        let digits = scales[last] == nil ? trimmed : String(trimmed.dropLast())
        guard let amount = Double(digits), amount.isFinite, amount >= 0 else { return nil }

        return Int(exactly: (amount * scale).rounded(.down))
    }

    private struct Refusal: Error {
        let check: AutoCompactWindowCheck
    }

    private static func findWindows(in file: AutoCompactSettingsFile) -> Result<AutoCompactWindows, Refusal> {
        switch file.read {
        case .missing:
            return .success(AutoCompactWindows())
        case .unreadable(let reason):
            return .failure(Refusal(check: .unreadable(file: file.path, reason: reason)))
        case .read(let data):
            guard let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
                return .failure(Refusal(check: .unreadable(file: file.path, reason: "it is not a JSON object")))
            }
            return .success(findWindows(in: root))
        }
    }

    private static func findWindows(in root: [String: Any]) -> AutoCompactWindows {
        var windows = AutoCompactWindows(shared: root[key].flatMap(parseTokens))
        windows.isEnabled = root[enabledKey] as? Bool
        windows.variable = findUsableVariable((root[envKey] as? [String: Any])?[variable])
        let models = root[modelsKey] as? [String: Any] ?? [:]
        for (model, entry) in models {
            guard let tokens = (entry as? [String: Any])?[key].flatMap(parseTokens) else { continue }
            windows.models[model] = tokens
        }

        return windows
    }
}

extension AutoCompactWindow {
    static func check(in world: PluginWorld, sessionModels: Set<String>) -> AutoCompactWindowCheck {
        let environment = world.ownEnvironment()
        let dropIns = world.listFiles(managedDropIns)
            .filter { $0.hasSuffix(".json") && !$0.hasPrefix(".") }
            .sorted()
            .map { managedDropIns + "/" + $0 }
            .filter { !world.isDirectory($0) }
        let config = CLIState.configDir(environment: environment, home: world.home())
        let user = config.appendingPathComponent("settings.json").path

        return check(
            environment: environment,
            managed: ([managedFile] + dropIns).map { AutoCompactSettingsFile(path: $0, read: world.readFile($0)) },
            user: AutoCompactSettingsFile(path: user, read: world.readFile(user)),
            sessionModels: sessionModels
        )
    }
}
