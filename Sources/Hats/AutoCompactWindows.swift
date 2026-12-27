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
        let spelled = models.keys.sorted().first { ClaudeModelName.getBase($0) == model }

        return models[model] ?? spelled.flatMap { models[$0] } ?? family.flatMap { models[$0] } ?? shared
    }

    func getCheck(layers: [AutoCompactWindows], sessionModels: Set<String>) -> AutoCompactWindowCheck {
        if isEnabled == false { return .enough }
        if let variable { return variable >= AutoCompactWindow.needed ? .enough : .small(models: []) }
        let isEnough: (String) -> Bool = { model in
            (layers.lazy.compactMap { $0.findWindow(of: model) }.first ?? 0) >= AutoCompactWindow.needed
        }
        guard !sessionModels.isEmpty else {
            let isEnoughForSome = isEnough("") || models.keys.contains { isEnough(ClaudeModelName.getBase($0)) }
            return isEnoughForSome ? .enough : .small(models: [])
        }
        let small = sessionModels.filter { !isEnough($0) }

        return small.isEmpty ? .enough : .small(models: small.sorted())
    }
}
