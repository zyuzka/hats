import Foundation

struct SignInLog {
    static let hiddenCode = "[code]"

    static var url: URL { StateDirectory.url.appendingPathComponent("last-sign-in.log") }

    private static let shortestCode = 8
    private static let unnamedCodes = [
        #"[A-Za-z0-9_-]{16,}#[A-Za-z0-9_-]{16,}"#,
        "(?<=" + NSRegularExpression.escapedPattern(for: SignInTranscript.prompt) + #" if prompted > )\S{20,}"#,
    ]

    let file: PrivateFile

    init(_ url: URL = SignInLog.url) { file = PrivateFile(url: url) }

    func write(_ transcript: SignInTranscript) throws {
        try file.replace(with: Data(Self.getHidden(transcript.text, codes: transcript.codes).utf8), onlyOver: nil)
    }

    func hideWhatWasWritten() throws {
        guard FileManager.default.fileExists(atPath: file.url.path) else { return }
        try file.closeToOthers()
        let earlier = try Data(contentsOf: file.url)
        let text = String(decoding: earlier, as: UTF8.self)
        let hidden = Self.getHidden(text, codes: [])
        guard hidden != text else { return }
        try file.replace(with: Data(hidden.utf8), onlyOver: earlier)
    }

    static func getHidden(_ text: String, codes: [String]) -> String {
        let halves = codes.flatMap { $0.split(separator: "#").map(String.init) }.filter { $0.count >= shortestCode }
        let secrets = (codes + halves).filter { !$0.isEmpty }.sorted { $0.count > $1.count }
        var hidden = secrets.reduce(text) { $0.replacingOccurrences(of: $1, with: hiddenCode) }
        for pattern in unnamedCodes {
            hidden = hidden.replacingOccurrences(
                of: pattern,
                with: hiddenCode,
                options: .regularExpression
            )
        }

        return JournalPrivacy.getHidden(hidden)
    }
}
