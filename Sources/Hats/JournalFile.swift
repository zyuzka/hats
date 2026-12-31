import Foundation

struct JournalFile {
    static let longest = 200_000
    static let linesKept = 500

    private static let lineEnd = UInt8(ascii: "\n")

    let file: PrivateFile

    init(_ url: URL) { file = PrivateFile(url: url) }

    init(_ file: PrivateFile) { self.file = file }

    func append(_ line: Data) {
        shorten()
        try? file.append(line)
    }

    func hideWhatWasWritten() throws {
        guard FileManager.default.fileExists(atPath: file.url.path) else { return }
        try file.closeToOthers()
        let earlier = try Data(contentsOf: file.url)
        let hidden = Self.getHidden(earlier)
        guard hidden != earlier else { return }
        try file.replace(with: hidden, onlyOver: earlier)
    }

    static func getHidden(_ journal: Data) -> Data {
        let lines = journal.split(separator: lineEnd, omittingEmptySubsequences: false)

        return Data(lines.map { getHidden(line: $0) }.joined(separator: [lineEnd]))
    }

    private static func getHidden(line: Data) -> Data {
        let text = String(decoding: line, as: UTF8.self)
        let hidden = JournalPrivacy.getHidden(text)

        return hidden == text ? line : Data(hidden.utf8)
    }

    private func shorten() {
        let size = try? FileManager.default.attributesOfItem(atPath: file.url.path)[.size] as? Int
        guard let size, size > Self.longest, let existing = try? Data(contentsOf: file.url) else { return }
        let kept = existing.split(separator: Self.lineEnd).suffix(Self.linesKept)
        try? file.replace(with: Data(kept.joined(separator: [Self.lineEnd])) + [Self.lineEnd], onlyOver: existing)
    }
}
