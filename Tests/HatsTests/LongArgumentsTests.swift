import XCTest
@testable import Hats

final class LongArgumentsTests: XCTestCase {
    private var home: URL!

    override func setUpWithError() throws {
        try super.setUpWithError()
        home = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        try "#include <unistd.h>\nint main(void) { sleep(30); return 0; }\n"
            .write(to: home.appendingPathComponent("wait.c"), atomically: true, encoding: .utf8)
        try run("/usr/bin/cc", ["-o", program.path, home.appendingPathComponent("wait.c").path]).waitUntilExit()
        try XCTSkipUnless(FileManager.default.isExecutableFile(atPath: program.path), "no C compiler")
    }

    override func tearDownWithError() throws {
        try FileManager.default.removeItem(at: home)
        try super.tearDownWithError()
    }

    private var program: URL { home.appendingPathComponent("wait-with-long-arguments") }

    private func run(_ path: String, _ arguments: [String], _ environment: [String: String]? = nil) throws -> Process {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = arguments
        if let environment { process.environment = environment }
        try process.run()

        return process
    }

    func testLongArgumentsNeitherHideNorReplaceTheVariablesOfASession() throws {
        let trap = "CLAUDE_CONFIG_DIR=/trap"
        let rows: [(name: String, arguments: [String])] = [
            ("4031 bytes", [String(repeating: "x", count: 4_031)]),
            ("4032 bytes", [String(repeating: "x", count: 4_032)]),
            ("4033 bytes", [String(repeating: "x", count: 4_033)]),
            ("letters outside English", [String(repeating: "ж", count: 100_000)]),
            ("many arguments", Array(repeating: trap, count: 4_000)),
            ("close to the limit of the system", [String(repeating: "y", count: 900_000), trap]),
        ]
        for row in rows {
            let process = try run(program.path, row.arguments, ["CLAUDE_CONFIG_DIR": "/right", "LAST": "end"])
            defer { process.terminate() }

            let read = ProcessEnvironment.read(pid: process.processIdentifier, keeping: ["CLAUDE_CONFIG_DIR", "LAST"])

            XCTAssertEqual(read, .read(["CLAUDE_CONFIG_DIR": "/right", "LAST": "end"]), row.name)
            XCTAssertEqual(
                ProcessEnvironment.findArguments(of: process.processIdentifier)?.dropFirst().map { $0 },
                row.arguments,
                row.name
            )
        }
    }
}
