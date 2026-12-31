import Foundation

struct SignInLog {
    static let hiddenCode = "[code]"
    static let header = "Hats sign-in log 2: the sign-in code and the email addresses are hidden"
    static let cleared = "cleared by this version: the earlier log could hold a sign-in code"

    static var url: URL { StateDirectory.url.appendingPathComponent("last-sign-in.log") }

    private static let shortestCode = 8

    let file: PrivateFile

    init(_ url: URL = SignInLog.url) { file = PrivateFile(url: url) }

    func write(_ transcript: SignInTranscript) throws {
        try requireAFileOfItsOwn()
        let text = Self.getHidden(transcript.text, codes: transcript.codes)
        try file.replace(with: Self.getContents(text), onlyOver: nil)
    }

    func clearTheEarlierLog() throws {
        try requireAFileOfItsOwn()
        try file.closeToOthers()
        guard let earlier = try file.read(), !earlier.starts(with: Self.getContents("")) else { return }
        try file.replace(with: Self.getContents(Self.cleared + "\n"), onlyOver: earlier)
    }

    private func requireAFileOfItsOwn() throws {
        guard !file.isALink else { throw PrivateFileError.leftALinkAlone(file.url.lastPathComponent) }
    }

    static func getHidden(_ text: String, codes: [String]) -> String {
        let parts = codes
            .flatMap { $0.split { $0 == "#" || $0.isWhitespace }.map(String.init) }
            .filter { $0.count >= shortestCode }
        let secrets = (codes + parts).filter { !$0.isEmpty }.sorted { $0.count > $1.count }
        let hidden = secrets.reduce(text) { $0.replacingOccurrences(of: $1, with: hiddenCode) }

        return JournalPrivacy.getHidden(text: hidden)
    }

    private static func getContents(_ text: String) -> Data { Data((header + "\n" + text).utf8) }
}
