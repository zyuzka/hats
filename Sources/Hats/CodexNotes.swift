import Darwin
import Foundation

enum CodexNotes {
    static let folderName = "hats-codex-notes"
    static let largestState = 64 * 1024

    static var folder: URL {
        let temporary = ProcessInfo.processInfo.environment["TMPDIR"].flatMap { $0.isEmpty ? nil : $0 } ?? "/tmp"

        return URL(fileURLWithPath: temporary).appendingPathComponent(folderName)
    }

    static func findRefusal(for session: String, endedAt: Date, in folder: URL) -> String? {
        guard hasNote(for: session, in: folder) else { return "noNote" }

        return isStale(for: session, endedAt: endedAt, in: folder) ? "staleNote" : nil
    }

    static func isStale(for session: String, endedAt: Date, in folder: URL) -> Bool {
        let state = folder.appendingPathComponent(session + ".state.json")
        guard let note = findRegularFile(folder.appendingPathComponent(session + ".md")),
              let file = findRegularFile(state),
              file.st_size <= largestState,
              let data = try? Data(contentsOf: state),
              let fields = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let handed = fields["handed"] as? Int,
              handed == note.st_mtimespec.tv_sec * 1_000_000_000 + note.st_mtimespec.tv_nsec,
              let stamp = fields["handed_at"] as? String,
              let handedAt = CodexContinue.findTime(stamp)
        else { return false }
        let isWholeSecond = CodexContinue.stamps.date(from: stamp) != nil
        let end = isWholeSecond ? Date(timeIntervalSince1970: endedAt.timeIntervalSince1970.rounded(.down)) : endedAt

        return handedAt < end || fields["stale"] as? Bool == true
    }

    static func hasNote(for session: String, in folder: URL) -> Bool {
        guard CodexContinue.isASessionID(session), isOwnPrivateFolder(folder) else { return false }

        return findRegularFile(folder.appendingPathComponent(session + ".md")) != nil
    }

    private static func findRegularFile(_ url: URL) -> stat? {
        var info = stat()
        guard lstat(url.path, &info) == 0, info.st_mode & S_IFMT == S_IFREG else { return nil }

        return info
    }

    static func isOwnPrivateFolder(_ folder: URL) -> Bool {
        var info = stat()
        guard lstat(folder.path, &info) == 0 else { return false }
        let isFolder = info.st_mode & S_IFMT == S_IFDIR
        let isPrivate = info.st_mode & 0o777 == 0o700

        return isFolder && isPrivate && info.st_uid == getuid()
    }
}
