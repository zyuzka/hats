import Foundation

struct JournalFile {
    static let longest = 200_000
    static let longestKept = longest / 2
    static let linesKept = 500

    private static let lineEnd = UInt8(ascii: "\n")

    let file: PrivateFile
    let getHats: () -> JournalHats

    func append(_ line: Data) {
        shorten()
        try? file.append(line)
    }

    func hideWhatWasWritten() throws {
        try file.closeToOthers()
        guard let earlier = try file.read() else { return }
        let hidden = Self.withALineEnd(Self.getHidden(earlier, of: getHats()))
        guard hidden != earlier else { return }
        try file.replace(with: hidden, onlyOver: earlier)
    }

    private static func withALineEnd(_ journal: Data) -> Data {
        journal.isEmpty || journal.last == lineEnd ? journal : journal + [lineEnd]
    }

    private static func getHidden(_ journal: Data, of hats: JournalHats) -> Data {
        let lines = journal.split(separator: lineEnd, omittingEmptySubsequences: false)

        return Data(lines.map { getHidden(line: $0, of: hats) }.joined(separator: [lineEnd]))
    }

    private static func getHidden(line: Data, of hats: JournalHats) -> Data {
        let text = String(decoding: line, as: UTF8.self)
        let hidden = JournalPrivacy.getHidden(hats.getNumbered(text))

        return hidden == text ? line : Data(hidden.utf8)
    }

    private func shorten() {
        guard let size = file.size, size > Self.longest, let existing = try? file.read() else { return }
        let hats = getHats()
        let last = existing.split(separator: Self.lineEnd)
            .suffix(Self.linesKept)
            .map { Self.getHidden(line: $0, of: hats) + [Self.lineEnd] }
        var room = Self.longestKept
        let kept = last.reversed().filter { line in
            guard line.count <= room else { return false }
            room -= line.count

            return true
        }
        try? file.replace(with: Data(kept.reversed().joined()), onlyOver: existing)
    }
}
