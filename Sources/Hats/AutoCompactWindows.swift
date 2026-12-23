import Foundation

struct AutoCompactWindows: Equatable {
    var shared: Int?
    var models: [String: Int] = [:]
    var isEnabled: Bool?
    var variable: Int?

    mutating func takeMissing(from lower: AutoCompactWindows) {
        if shared == nil { shared = lower.shared }
        if isEnabled == nil { isEnabled = lower.isEnabled }
        if variable == nil { variable = lower.variable }
        for (model, tokens) in lower.models where models[model] == nil {
            models[model] = tokens
        }
    }

    mutating func takeAll(from later: AutoCompactWindows) {
        if let tokens = later.shared { shared = tokens }
        if let enabled = later.isEnabled { isEnabled = enabled }
        if let tokens = later.variable { variable = tokens }
        models.merge(later.models) { _, later in later }
    }

    func findWindow(of model: String) -> Int? {
        let family = ClaudeModelName.getFamily(model)
        let own = models.first { ClaudeModelName.getBase($0.key) == model } ?? models.first { $0.key == family }

        return own?.value ?? shared
    }

    func getCheck(layers: [AutoCompactWindows], sessionModels: Set<String>) -> AutoCompactWindowCheck {
        if isEnabled == false { return .enough }
        if variable != nil || sessionModels.isEmpty { return isEnoughForSomeModel ? .enough : .small(models: []) }
        let small = sessionModels.filter { model in
            (layers.lazy.compactMap { $0.findWindow(of: model) }.first ?? 0) < AutoCompactWindow.needed
        }

        return small.isEmpty ? .enough : .small(models: small.sorted())
    }

    private var isEnoughForSomeModel: Bool {
        if let variable { return variable >= AutoCompactWindow.needed }

        return (shared ?? 0) >= AutoCompactWindow.needed || models.values.contains { $0 >= AutoCompactWindow.needed }
    }
}
