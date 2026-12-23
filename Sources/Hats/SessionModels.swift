import Foundation

struct SessionModels {
    static let horizon: TimeInterval = 24 * 3600

    private var seen: [String: Date] = [:]

    mutating func note(_ windows: [SessionWindow]) {
        for window in windows {
            guard let model = window.findMillionModel() else { continue }
            seen[model] = max(seen[model] ?? .distantPast, window.measuredAt)
        }
    }

    func getRecent(at now: Date) -> Set<String> {
        Set(seen.filter { abs(now.timeIntervalSince($0.value)) <= Self.horizon }.keys)
    }
}

extension SessionWindow {
    func findMillionModel() -> String? {
        guard let model, ClaudeModelName.isName(model) else { return nil }
        let isAMillion = window.map { $0 >= AutoCompactWindow.needed } ?? ClaudeModelName.isOfAMillionByName(model)

        return isAMillion ? ClaudeModelName.getBase(model) : nil
    }
}
