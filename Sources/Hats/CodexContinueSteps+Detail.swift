import Foundation

extension CodexContinueSteps {
    static func getOutcome(_ outcome: CodexContinueOutcome, keeping turnsDetail: String?) -> CodexContinueOutcome {
        guard let turnsDetail, case .failed(let reason, let detail) = outcome else { return outcome }

        return .failed(reason, detail: "\(turnsDetail); \(detail)")
    }

    static func failure(_ reason: String, _ error: Error) -> CodexContinueOutcome {
        .failed(reason, detail: getDetail(error))
    }

    static func getDetail(_ error: Error) -> String {
        let known = CodexServiceError.create(from: error)

        return "\(known.reason): \(known.detail)"
    }
}
