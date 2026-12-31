import Foundation

enum PrivateFileError: LocalizedError, Equatable {
    case readBackDiffered
    case changedMeanwhile
    case notAPlainFile(String)
    case tooManyLinks(String)
    case leftALinkAlone(String)
    case notReplaced(String, reason: String)

    var errorDescription: String? {
        switch self {
        case .readBackDiffered: return "the new file does not read back as it was written"
        case .changedMeanwhile: return "the file changed while its new version was written"
        case .notAPlainFile(let name): return "\(name) is not a plain file"
        case .tooManyLinks(let name): return "\(name) is a link that leads to too many other links"
        case .leftALinkAlone(let name): return "\(name) is a link, so the file it leads to stays as it is"
        case .notReplaced(let name, let reason): return "\(name) could not be replaced: \(reason)"
        }
    }
}
