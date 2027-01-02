import XCTest
@testable import Hats

final class PluginFilesTests: XCTestCase {
    func testAFileOrFolderAnotherUserCanChangeIsNamed() throws {
        let files = try ClaudeCopyFiles()
        defer { files.removeAll() }
        let file = try files.add("real", ClaudeCopyFiles.stub)
        let link = files.folder.appendingPathComponent("links/claude").path
        let real = files.folder.appendingPathComponent("real").path
        let links = files.folder.appendingPathComponent("links").path
        try FileManager.default.createDirectory(atPath: links, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(atPath: link, withDestinationPath: file)
        XCTAssertNil(PluginFiles.findOwnerTrouble(of: link))
        XCTAssertNil(PluginFiles.findOwnerTrouble(of: "/bin/sh"), "root is trusted")

        for place in [file, real, links] {
            try FileManager.default.setAttributes([.posixPermissions: 0o777], ofItemAtPath: place)
            let trouble = PluginFiles.findOwnerTrouble(of: link)
            XCTAssertTrue(trouble?.hasPrefix("every user can change") == true, "\(place): \(trouble ?? "-")")
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: place)
        }
        let stranger = PluginFiles.findOwnerTrouble(of: link, user: getuid() + 1)
        XCTAssertTrue(stranger?.hasSuffix("belongs to another user") == true, stranger ?? "-")
    }

    private var folder: URL!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("plugin-files-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try FileManager.default.removeItem(at: folder)
    }

    private func path(_ name: String) -> String { folder.appendingPathComponent(name).path }

    func testOneClaudeIsFoundOnceWithEachOfItsLinks() throws {
        for name in ["real", "other"] { try Data().write(to: URL(fileURLWithPath: path(name))) }
        let links = [(".local/bin", "real"), ("second/bin", "other"), ("node/bin", "real")].map { place, name in
            (folder: path(place), file: path(name))
        }
        for link in links {
            try FileManager.default.createDirectory(atPath: link.folder, withIntermediateDirectories: true)
            try FileManager.default.createSymbolicLink(atPath: link.folder + "/claude", withDestinationPath: link.file)
        }
        let spellings = links.flatMap { [$0.folder, $0.folder + "/", "/" + $0.folder, $0.folder + "/."] }

        let found = InstalledCLIs.find(
            home: folder.path,
            environment: ["PATH": spellings.joined(separator: ":")],
            isExecutable: { $0.contains(self.folder.lastPathComponent) && FileManager.default.fileExists(atPath: $0) },
            isSameFile: PluginFiles.isSameFile
        )

        XCTAssertEqual(found.map(\.links), [
            [links[0].folder + "/claude", links[2].folder + "/claude"],
            [links[1].folder + "/claude"],
        ])
    }

    func testTwoNamesOfOneInodeAreOneClaude() throws {
        for name in ["a", "b"] {
            try FileManager.default.createDirectory(atPath: path(name), withIntermediateDirectories: true)
        }
        try Data().write(to: URL(fileURLWithPath: path("a/claude")))
        try FileManager.default.linkItem(atPath: path("a/claude"), toPath: path("b/claude"))
        let links = [path("a/claude"), path("b/claude")]

        XCTAssertEqual(InstalledCLI.createList(of: links, isSameFile: PluginFiles.isSameFile).map(\.links), [links])
    }

    func testAMissingFileIsMissing() {
        XCTAssertEqual(PluginFiles.getContents(of: path("settings.json")), .missing)
    }

    func testAFolderInPlaceOfTheFileIsUnreadable() throws {
        try FileManager.default.createDirectory(atPath: path("settings.json"), withIntermediateDirectories: false)

        let read = PluginFiles.getContents(of: path("settings.json"))

        XCTAssertEqual(read, .unreadable("it is not a regular file"))
        XCTAssertTrue(PluginFiles.isDirectory(path("settings.json")))
    }

    func testARegularFileIsRead() throws {
        try Data("{}\n".utf8).write(to: URL(fileURLWithPath: path("settings.json")))

        XCTAssertEqual(PluginFiles.getContents(of: path("settings.json")), .read(Data("{}\n".utf8)))
        XCTAssertFalse(PluginFiles.isDirectory(path("settings.json")))
    }

    func testALinkAndItsTargetAreTheSameFile() throws {
        try Data("x".utf8).write(to: URL(fileURLWithPath: path("python3")))
        try FileManager.default.createSymbolicLink(atPath: path("link"), withDestinationPath: path("python3"))

        XCTAssertTrue(PluginFiles.isSameFile(path("link"), path("python3")))
    }

    func testTwoDifferentFilesAreNotTheSame() throws {
        try Data("x".utf8).write(to: URL(fileURLWithPath: path("one")))
        try Data("x".utf8).write(to: URL(fileURLWithPath: path("two")))

        XCTAssertFalse(PluginFiles.isSameFile(path("one"), path("two")))
        XCTAssertFalse(PluginFiles.isSameFile(path("one"), path("missing")))
    }
}
