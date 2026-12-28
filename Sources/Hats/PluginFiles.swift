import Darwin
import Foundation

enum PluginFiles {
    static let readCap = 4 << 20

    static func getContents(of path: String) -> PluginFileRead {
        var facts = stat()
        guard stat(path, &facts) == 0 else {
            if errno == ENOENT { return .missing }
            return .unreadable(String(cString: strerror(errno)))
        }
        guard facts.st_mode & S_IFMT == S_IFREG else { return .unreadable("it is not a regular file") }
        guard facts.st_size <= readCap else { return .unreadable("it is larger than \(readCap >> 20) MB") }
        do {
            return .read(try Data(contentsOf: URL(fileURLWithPath: path)))
        } catch {
            return .unreadable(error.localizedDescription)
        }
    }

    static func isDirectory(_ path: String) -> Bool {
        var facts = stat()
        guard stat(path, &facts) == 0 else { return false }

        return facts.st_mode & S_IFMT == S_IFDIR
    }

    static func isExecutableFile(_ path: String) -> Bool {
        var facts = stat()
        guard stat(path, &facts) == 0, facts.st_mode & S_IFMT == S_IFREG else { return false }

        return access(path, X_OK) == 0
    }

    static func findOwnerTrouble(of path: String, user: uid_t = getuid()) -> String? {
        guard let resolved = realpath(path, nil) else { return nil }
        defer { free(resolved) }
        let file = String(cString: resolved)
        let places = [
            file,
            URL(fileURLWithPath: file).deletingLastPathComponent().path,
            URL(fileURLWithPath: path).deletingLastPathComponent().path,
        ]
        for place in places {
            var facts = stat()
            guard stat(place, &facts) == 0 else { continue }
            if facts.st_uid != 0, facts.st_uid != user { return "\(place) belongs to another user" }
            if facts.st_mode & S_IWOTH != 0 { return "every user can change \(place)" }
        }

        return nil
    }

    static func isSameFile(_ first: String, _ second: String) -> Bool {
        var one = stat()
        var other = stat()
        guard stat(first, &one) == 0, stat(second, &other) == 0 else { return false }

        return one.st_dev == other.st_dev && one.st_ino == other.st_ino
    }
}

typealias PathTest = (String) -> Bool
typealias PathPairTest = (String, String) -> Bool

enum InstalledCLIs {
    static func getKnownPaths(home: String) -> [String] {
        [
            "/opt/homebrew/bin/claude",
            "/usr/local/bin/claude",
            home + "/.local/bin/claude",
            home + "/.claude/local/claude",
        ]
    }

    static func find(
        home: String,
        environment: [String: String],
        isExecutable: PathTest,
        isSameFile: PathPairTest
    ) -> [InstalledCLI] {
        let known = getKnownPaths(home: home)
        let onPath = (environment["PATH"] ?? "")
            .split(separator: ":")
            .filter { $0.hasPrefix("/") }
            .map { getTidyPath(String($0) + "/claude") }

        return InstalledCLI.createList(of: (known + onPath).filter(isExecutable), isSameFile: isSameFile)
    }

    static func getTidyPath(_ path: String) -> String {
        "/" + path.split(separator: "/").filter { $0 != "." }.joined(separator: "/")
    }
}
