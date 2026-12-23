import Foundation

extension SessionWindow {
    static let modelHorizon: TimeInterval = 24 * 3600
    static let modelPattern = "^claude-[a-z0-9.-]{1,60}$"
    static let modelDatePattern = "-[0-9]{8}$"

    static func getModels(_ windows: [SessionWindow], now: Date) -> Set<String> {
        Set(windows.compactMap { $0.findModel(at: now) })
    }

    private func findModel(at now: Date) -> String? {
        guard abs(now.timeIntervalSince(measuredAt)) <= Self.modelHorizon,
              let window, window >= AutoCompactWindow.needed,
              let model, model.range(of: Self.modelPattern, options: .regularExpression) != nil
        else { return nil }

        return model.replacingOccurrences(of: Self.modelDatePattern, with: "", options: .regularExpression)
    }
}
