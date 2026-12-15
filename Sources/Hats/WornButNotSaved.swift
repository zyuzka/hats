import Foundation

struct WornButNotSaved: LocalizedError {
    let cause: Error

    var errorDescription: String? { cause.localizedDescription }
}
