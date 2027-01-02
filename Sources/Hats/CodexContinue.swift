import Foundation

struct CodexWindowMark: Equatable {
    let session: String
    let percent: Int
    let event: String?
    let writtenAt: Date
    var endPercent: Int?

    var fillAfterTheTurn: Int { max(percent, endPercent ?? percent) }
}

struct CodexWindowScan: Equatable {
    var marks: [CodexWindowMark] = []
    var present: Set<String> = []
}

enum CodexContinue {
    static let folderName = "codex-windows"
    static let endOfTurn = "Stop"
    static let turnStart = "UserPromptSubmit"
    static let idleFor: TimeInterval = 20
    static let freshFor: TimeInterval = 10 * 60
    static let largestFile = 64 * 1024
    static let stamps = ISO8601DateFormatter()
    static let exactStamps: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]

        return formatter
    }()

    static func findTime(_ text: String) -> Date? {
        exactStamps.date(from: text) ?? stamps.date(from: text)
    }

    static func scan(_ folder: URL, now: Date) -> CodexWindowScan {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        var scan = CodexWindowScan()
        for name in names where name.hasSuffix(".json") && !name.hasPrefix(".") {
            let url = folder.appendingPathComponent(name)
            let stem = url.deletingPathExtension().lastPathComponent
            guard isASessionID(stem) else { continue }
            scan.present.insert(stem)
            if let mark = read(url, session: stem, now: now) { scan.marks.append(mark) }
        }

        return scan
    }

    static func isUnchanged(_ mark: CodexWindowMark, in folder: URL, now: Date) -> Bool {
        findCurrent(
            of: mark,
            in: folder,
            now: now
        ) == mark
    }

    static func hasNewerEndOfTurn(
        than mark: CodexWindowMark,
        in folder: URL,
        now: Date
    ) -> Bool {
        guard let current = findCurrent(
            of: mark,
            in: folder,
            now: now
        ) else { return false }

        let isATurnMark = current.event == endOfTurn || current.event == turnStart

        return isATurnMark && current.writtenAt > mark.writtenAt
    }

    static func isFresh(_ mark: CodexWindowMark, now: Date) -> Bool {
        now.timeIntervalSince(mark.writtenAt) <= freshFor
    }

    static func isASessionID(_ text: String) -> Bool {
        (1...80).contains(text.count) && text.allSatisfy { ($0.isASCII && $0.isLetter) || $0.isASCIIDigit || $0 == "-" }
    }

    private static func findCurrent(
        of mark: CodexWindowMark,
        in folder: URL,
        now: Date
    ) -> CodexWindowMark? {
        read(
            folder.appendingPathComponent("\(mark.session).json"),
            session: mark.session,
            now: now
        )
    }

    private static func read(_ url: URL, session: String, now: Date) -> CodexWindowMark? {
        let keys: Set<URLResourceKey> = [.isRegularFileKey, .fileSizeKey, .contentModificationDateKey]
        guard let values = try? url.resourceValues(forKeys: keys),
              values.isRegularFile == true,
              (values.fileSize ?? .max) <= largestFile,
              let modified = values.contentModificationDate,
              now.timeIntervalSince(modified) <= freshFor,
              let data = try? Data(contentsOf: url),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              object["session"] as? String == session,
              let percent = object["percent"] as? Int
        else { return nil }
        let stamp = (object["written_at"] as? String).flatMap(findTime)

        return CodexWindowMark(
            session: session,
            percent: percent,
            event: object["event"] as? String,
            writtenAt: stamp ?? modified,
            endPercent: object["end_percent"] as? Int
        )
    }
}
