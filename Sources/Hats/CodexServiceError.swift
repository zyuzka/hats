import Foundation

enum CodexServiceError: Error, Equatable {
    case noService(String)
    case handshake(String)
    case refused(code: Int, message: String)
    case timedOut(String)
    case closed
    case badAnswer(String)

    static func create(from error: Error) -> CodexServiceError {
        error as? CodexServiceError ?? .badAnswer(String(describing: error))
    }

    var reason: String {
        switch self {
        case .noService: return "noService"
        case .handshake: return "handshake"
        case .refused: return "refused"
        case .timedOut: return "timedOut"
        case .closed: return "closed"
        case .badAnswer: return "badAnswer"
        }
    }

    var detail: String {
        switch self {
        case .noService(let text), .handshake(let text), .timedOut(let text), .badAnswer(let text):
            return text
        case .refused(let code, let message):
            return "\(code) \(message)"
        case .closed:
            return "the service closed the connection"
        }
    }
}
