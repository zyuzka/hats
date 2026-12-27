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

    func testEveryLinkToOneClaudeIsFoundAndAPathOnlyOnce() throws {
        let real = path("real")
        try Data().write(to: URL(fileURLWithPath: real))
        let places = [".local/bin", "node/bin"].map(path)
        for place in places {
            try FileManager.default.createDirectory(atPath: place, withIntermediateDirectories: true)
            try FileManager.default.createSymbolicLink(atPath: place + "/claude", withDestinationPath: real)
        }

        let found = InstalledCLIs.find(
            home: folder.path,
            environment: ["PATH": (places + places).joined(separator: ":")],
            isExecutable: { $0.hasPrefix(self.folder.path) && FileManager.default.fileExists(atPath: $0) }
        )

        XCTAssertEqual(found, places.map { $0 + "/claude" })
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
