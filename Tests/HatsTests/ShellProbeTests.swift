import XCTest
@testable import Hats

final class ShellProbeTests: XCTestCase {
    private static let unset = "UNSET"

    private func sourcing(
        _ block: String,
        shell: String = "/bin/zsh",
        arguments: [String] = ["-f"],
        adding extras: [String: String] = [:],
        reading name: String = ShellEnvironment.baseURLName
    ) throws -> String {
        let file = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("hats-probe-\(UUID().uuidString).sh")
        defer { try? FileManager.default.removeItem(at: file) }
        try (block + "\nprintf '%s' \"${\(name):-\(Self.unset)}\"\n")
            .write(to: file, atomically: true, encoding: .utf8)

        var environment = ProcessInfo.processInfo.environment
        for stripped in [ShellEnvironment.baseURLName,
                         "_CLAUDE_CODE_ASSUME_FIRST_PARTY_BASE_URL",
                         "CLAUDE_GATEWAY_ALLOW_LOOPBACK",
                         ShellEnvironment.accountDialogName] {
            environment.removeValue(forKey: stripped)
        }
        environment.merge(extras) { _, new in new }

        let process = Process()
        process.executableURL = URL(fileURLWithPath: shell)
        process.arguments = arguments + [file.path]
        process.environment = environment
        let output = Pipe()
        process.standardOutput = output
        process.standardError = Pipe()
        try process.run()
        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return String(data: data, encoding: .utf8) ?? ""
    }

    override func setUpWithError() throws {
        try XCTSkipIf(
            (ProcessInfo.processInfo.environment[StateDirectory.overrideName] ?? "").isEmpty,
            "these tests write into the state folder of Hats"
        )
        XCTAssertNil(GatewayCheckFile.sync(isServing: true, keepsSessions: false))
    }

    override func tearDown() {
        if !(ProcessInfo.processInfo.environment[StateDirectory.overrideName] ?? "").isEmpty {
            XCTAssertNil(GatewayCheckFile.sync(isServing: false, keepsSessions: false))
        }
        super.tearDown()
    }

    private func exported(from block: String, adding extras: [String: String] = [:]) throws -> String {
        try sourcing(block, adding: extras)
    }

    private func listener(_ answer: @escaping (NIOTestListener.Request) -> NIOTestListener.Answer) throws
        -> NIOTestListener {
        let made = NIOTestListener()
        made.onRequest = answer
        try made.start()
        return made
    }

    private func block(for port: Int, dialect: ShellDialect = .posix) -> String {
        ShellEnvironment.block(baseURL: "http://127.0.0.1:\(port)", dialect: dialect)
    }

    func testOnlyOurOwnGatewayMakesTheBlockExport() throws {
        let ours = GatewayServer(
            port: 0,
            refusal: nil,
            usageSink: nil
        )
        try ours.start()
        defer { ours.stop() }
        let port = try XCTUnwrap(ours.boundPort)
        XCTAssertEqual(try exported(from: block(for: port)), "http://127.0.0.1:\(port)",
                       "the gateway knows the key of the script")
        XCTAssertNil(GatewayCheckFile.sync(isServing: false, keepsSessions: false))
        XCTAssertEqual(try exported(from: block(for: port)), Self.unset, "without the script nothing is trusted")
    }

    func testAScriptThatHatsCouldNotUpdateIsNotConfirmed() throws {
        let ours = GatewayServer(port: 0, refusal: nil, usageSink: nil)
        try ours.start()
        defer { ours.stop() }
        let port = try XCTUnwrap(ours.boundPort)
        defer { GatewayCheckGate.shared.setOpen(true) }

        GatewayCheckGate.shared.setOpen(false)
        XCTAssertEqual(try exported(from: block(for: port)), Self.unset, "it may hold an earlier setting")

        GatewayCheckGate.shared.setOpen(true)
        XCTAssertEqual(try exported(from: block(for: port)), "http://127.0.0.1:\(port)")
    }

    func testALongAnswerIsCutAndRefused() throws {
        let talker = try listener { request in
            let nonce = GatewayCheck.findNonce(in: request.path) ?? ""
            let port = Int(request.headers["Host"]?.split(separator: ":").last ?? "0") ?? 0
            let right = GatewayCheck.ofThisLaunch.getAnswer(to: nonce, port: port)
            return .fixed(status: 200, headers: [:], body: right + String(repeating: "x", count: 1_000_000))
        }
        defer { talker.stop() }

        XCTAssertEqual(try exported(from: block(for: talker.port)), Self.unset)
    }

    func testTheCurlSettingsOfTheUserDoNotSpoilTheAnswer() throws {
        let ours = GatewayServer(port: 0, refusal: nil, usageSink: nil)
        try ours.start()
        defer { ours.stop() }
        let port = try XCTUnwrap(ours.boundPort)
        let home = FileManager.default.temporaryDirectory.appendingPathComponent("curlrc-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: home) }
        try Data("include\nwrite-out = \"%{http_code}\"\n".utf8).write(to: home.appendingPathComponent(".curlrc"))

        XCTAssertEqual(
            try exported(from: block(for: port), adding: ["CURL_HOME": home.path]),
            "http://127.0.0.1:\(port)"
        )
    }

    func testTheAccountQuestionIsTurnedOffByTheSwitchOfThisMacNotByTheProfile() throws {
        let ours = GatewayServer(port: 0, refusal: nil, usageSink: nil)
        try ours.start()
        defer { ours.stop() }
        let port = try XCTUnwrap(ours.boundPort)
        let shared = block(for: port)

        for isOn in [false, true, false] {
            XCTAssertNil(GatewayCheckFile.sync(isServing: true, keepsSessions: isOn))
            for shell in ["/bin/zsh", "/bin/bash"] {
                let value = try sourcing(
                    shared,
                    shell: shell,
                    arguments: shell == "/bin/zsh" ? ["-f"] : [],
                    reading: ShellEnvironment.accountDialogName
                )
                XCTAssertEqual(value, isOn ? "1" : Self.unset, "\(shell), switch \(isOn)")
            }
        }
    }

    func testEveryWayAStrangerCanAnswerIsRefused() throws {
        let notFound = try listener { _ in .fixed(status: 404, headers: [:], body: "not found") }
        defer { notFound.stop() }
        XCTAssertEqual(try exported(from: block(for: notFound.port)), Self.unset,
                       "python3 -m http.server: 200 on / and 404 on the control path")

        let redirect = try listener {
            _ in .fixed(status: 302, headers: ["Location": "http://example.invalid/"], body: "")
        }
        defer { redirect.stop() }
        XCTAssertEqual(try exported(from: block(for: redirect.port)), Self.unset,
                       "curl -sf exits 0 on a 3xx — measured on curl 8.7.1 — so -f alone is not a guard")

        let catchAll = try listener { _ in .fixed(status: 200, headers: [:], body: "<html>hello</html>") }
        defer { catchAll.stop() }
        XCTAssertEqual(try exported(from: block(for: catchAll.port)), Self.unset,
                       "a stranger answering 200 to every path is the case a status-code check misses")

        let questions = Locked<[String]>([])
        let heard = Locked("")
        let replayer = try listener { request in
            questions.mutate { $0.append(request.path) }
            return .fixed(status: 200, headers: [:], body: heard.value)
        }
        defer { replayer.stop() }
        XCTAssertEqual(try exported(from: block(for: replayer.port)), Self.unset)
        let first = try XCTUnwrap(questions.value.first.flatMap(GatewayCheck.findNonce))
        heard.value = GatewayCheck.ofThisLaunch.getAnswer(to: first, port: replayer.port)
        XCTAssertEqual(try exported(from: block(for: replayer.port)), Self.unset,
                       "the right answer to the last question does not fit the next one")
        XCTAssertEqual(Set(questions.value).count, 2)

        let hats = GatewayServer(port: 0, refusal: nil, usageSink: nil)
        try hats.start()
        defer { hats.stop() }
        let other = try XCTUnwrap(hats.boundPort)
        let relay = try listener { request in
            let nonce = GatewayCheck.findNonce(in: request.path) ?? ""
            return .fixed(
                status: 200,
                headers: [:],
                body: GatewayCheck.ofThisLaunch.getAnswer(to: nonce, port: other)
            )
        }
        defer { relay.stop() }
        XCTAssertEqual(try exported(from: block(for: relay.port)), Self.unset,
                       "an answer passed on from Hats on another port is for that port")

        let impostor = try listener { _ in .fixed(status: 204, headers: [:], body: "") }
        defer { impostor.stop() }
        XCTAssertEqual(try exported(from: block(for: impostor.port)), Self.unset,
                       "a 2xx that is not 200 carries no body either")
    }

    func testAProxyInTheEnvironmentCannotAnswerForTheGateway() throws {
        let vacatedPort = NIOTestListener()
        try vacatedPort.start()
        let deadPort = vacatedPort.port
        vacatedPort.stop()
        let proxy = try listener { request in
            let nonce = request.path.components(separatedBy: GatewayPaths.probe).last ?? ""
            return .fixed(
                status: 200,
                headers: [:],
                body: GatewayCheck.ofThisLaunch.getAnswer(to: nonce, port: deadPort)
            )
        }
        defer { proxy.stop() }

        let viaProxy = ["http_proxy": "http://127.0.0.1:\(proxy.port)",
                        "all_proxy": "http://127.0.0.1:\(proxy.port)"]
        XCTAssertEqual(try exported(from: block(for: deadPort), adding: viaProxy), Self.unset,
                       "curl honours http_proxy even for a loopback URL — measured. This proxy gives the right "
                           + "answer, so only the request that never leaves saves us")
    }

    func testWithTheAppGoneNothingIsExported() throws {
        let vacated = NIOTestListener()
        try vacated.start()
        let deadPort = vacated.port
        vacated.stop()
        XCTAssertEqual(try exported(from: block(for: deadPort)), Self.unset,
                       "the block is litter, not a lie: claude runs directly, no uninstall step needed")
    }

    func testAllThreeVariablesCrossTheGuardTogether() throws {
        let ours = GatewayServer(
            port: 0,
            refusal: nil,
            usageSink: nil
        )
        try ours.start()
        defer { ours.stop() }
        let port = try XCTUnwrap(ours.boundPort)

        for name in [ShellEnvironment.baseURLName,
                     "_CLAUDE_CODE_ASSUME_FIRST_PARTY_BASE_URL",
                     "CLAUDE_GATEWAY_ALLOW_LOOPBACK"] {
            XCTAssertNotEqual(try sourcing(block(for: port), reading: name), Self.unset,
                              "\(name) is inside the same conditional and must be exported with the rest")
        }

        let vacated = NIOTestListener()
        try vacated.start()
        let deadPort = vacated.port
        vacated.stop()
        for name in ["_CLAUDE_CODE_ASSUME_FIRST_PARTY_BASE_URL", "CLAUDE_GATEWAY_ALLOW_LOOPBACK"] {
            XCTAssertEqual(try sourcing(block(for: deadPort), reading: name), Self.unset,
                           "\(name) must not escape the guard either")
        }
    }

    func testTheCshBlockIsRunByCshAndNotOnlyParsedByIt() throws {
        let csh = "/bin/tcsh"
        try XCTSkipUnless(FileManager.default.isExecutableFile(atPath: csh))
        let ours = GatewayServer(
            port: 0,
            refusal: nil,
            usageSink: nil
        )
        try ours.start()
        defer { ours.stop() }
        let port = try XCTUnwrap(ours.boundPort)

        let script = block(for: port, dialect: .csh) + "\nprintenv \(ShellEnvironment.baseURLName)\n"
        let file = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("hats-probe-\(UUID().uuidString).csh")
        defer { try? FileManager.default.removeItem(at: file) }
        try script.write(to: file, atomically: true, encoding: .utf8)

        var environment = ProcessInfo.processInfo.environment
        environment.removeValue(forKey: ShellEnvironment.baseURLName)
        let process = Process()
        process.executableURL = URL(fileURLWithPath: csh)
        process.arguments = ["-f", file.path]
        process.environment = environment
        let output = Pipe()
        process.standardOutput = output
        process.standardError = Pipe()
        try process.run()
        let seen = String(data: output.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
        process.waitUntilExit()
        XCTAssertEqual(seen.trimmingCharacters(in: .whitespacesAndNewlines),
                       "http://127.0.0.1:\(port)",
                       "the csh conditional was only ever syntax-checked; this runs it")
    }

    func testTheProbeIsBoundedByItsOwnTimeoutAndNotByAGenerousGuess() throws {
        let stalling = try listener { _ in .stalled(seconds: 30) }
        defer { stalling.stop() }
        let started = Date()
        XCTAssertEqual(try exported(from: block(for: stalling.port)), Self.unset)
        let spent = Date().timeIntervalSince(started)
        XCTAssertLessThan(spent, Double(ShellEnvironment.probeTimeoutSeconds) + 1.5,
                          "a server that accepts and never answers must cost one shell start "
                              + "\(ShellEnvironment.probeTimeoutSeconds) s, not a hang")
    }
}
