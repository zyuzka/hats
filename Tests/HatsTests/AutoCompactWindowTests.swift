import XCTest
@testable import Hats

final class AutoCompactWindowTests: XCTestCase {
    private let dropIns = AutoCompactWindow.managedDropIns

    private func json(_ object: [String: Any]) -> PluginFileRead {
        .read((try? JSONSerialization.data(withJSONObject: object)) ?? Data())
    }

    private func model(_ name: String, _ window: Any) -> [String: Any] {
        [AutoCompactWindow.modelsKey: [name: [AutoCompactWindow.key: window]]]
    }

    private func check(_ fake: FakePluginWorld, sessionModels: Set<String> = []) -> AutoCompactWindowCheck {
        AutoCompactWindow.check(in: fake.world(), sessionModels: sessionModels)
    }

    private func userFile(_ fake: FakePluginWorld, _ object: [String: Any]) {
        fake.files[FakePluginWorld.settings] = json(object)
    }

    func testAModelEntryOf1MIsEnough() {
        let fake = FakePluginWorld()
        userFile(fake, model("claude-opus-5-5", 1_000_000))

        XCTAssertEqual(check(fake), .enough)
    }

    func testOneModelAt1MAndAnotherAt400kIsEnough() {
        let fake = FakePluginWorld()
        userFile(fake, [AutoCompactWindow.modelsKey: [
            "claude-opus-5-5": [AutoCompactWindow.key: 1_000_000],
            "claude-sonnet-5-5": [AutoCompactWindow.key: 400_000],
        ]])

        XCTAssertEqual(check(fake), .enough)
    }

    func testAModelOfASessionWithoutItsOwnWindowIsNamed() {
        let fake = FakePluginWorld()
        userFile(fake, model("claude-opus-5-5", 1_000_000))

        XCTAssertEqual(
            check(fake, sessionModels: ["claude-sonnet-5-6", "claude-opus-5-6", "claude-opus-5-5"]),
            .small(models: ["claude-opus-5-6", "claude-sonnet-5-6"])
        )
        XCTAssertEqual(check(fake, sessionModels: ["claude-opus-5-5"]), .enough)
    }

    func testTheSharedWindowServesAModelWithoutAnEntryAndTheEntryWinsOverIt() {
        let fake = FakePluginWorld()
        var settings = model("claude-opus-5-5", 400_000)
        settings[AutoCompactWindow.key] = 1_000_000
        userFile(fake, settings)

        XCTAssertEqual(check(fake, sessionModels: ["claude-opus-5-6"]), .enough)
        XCTAssertEqual(check(fake, sessionModels: ["claude-opus-5-5"]), .small(models: ["claude-opus-5-5"]))
    }

    func testTheManagedFileDecidesForAModelBeforeTheUserFile() {
        let rows: [(managed: Int, user: Int, expected: AutoCompactWindowCheck)] = [
            (400_000, 1_000_000, .small(models: ["claude-opus-5-6"])),
            (1_000_000, 400_000, .enough),
        ]
        for row in rows {
            let fake = FakePluginWorld()
            fake.files[AutoCompactWindow.managedFile] = json([AutoCompactWindow.key: row.managed])
            userFile(fake, model("claude-opus-5-6", row.user))

            XCTAssertEqual(check(fake, sessionModels: ["claude-opus-5-6"]), row.expected, "managed \(row.managed)")
        }
    }

    func testAnEntryUnderAnotherSpellingOfTheModelCounts() {
        for key in ["claude-opus-5-6[1m]", "claude-opus-5-6-20261215", "claude-opus-5-6-20261215[1m]", "opus"] {
            let fake = FakePluginWorld()
            userFile(fake, model(key, 1_000_000))

            XCTAssertEqual(check(fake, sessionModels: ["claude-opus-5-6"]), .enough, key)
            XCTAssertEqual(
                check(fake, sessionModels: ["claude-sonnet-5-6"]),
                .small(models: ["claude-sonnet-5-6"]),
                key
            )
        }
    }

    func testTheExactNameWinsOverAnotherSpellingOfTheModel() {
        let fake = FakePluginWorld()
        userFile(fake, [AutoCompactWindow.modelsKey: [
            "claude-opus-5-6": [AutoCompactWindow.key: 1_000_000],
            "claude-opus-5-6[1m]": [AutoCompactWindow.key: 400_000],
            "opus": [AutoCompactWindow.key: 400_000],
        ]])

        XCTAssertEqual(check(fake, sessionModels: ["claude-opus-5-6"]), .enough)
    }

    func testTheVariableAndCompactionTurnedOffDecideForEveryModel() {
        let fake = FakePluginWorld()
        fake.environment[AutoCompactWindow.variable] = "1M"
        XCTAssertEqual(check(fake, sessionModels: ["claude-opus-5-6"]), .enough)

        fake.environment[AutoCompactWindow.variable] = "400k"
        XCTAssertEqual(check(fake, sessionModels: ["claude-opus-5-6"]), .small(models: []))

        let off = FakePluginWorld()
        userFile(off, [AutoCompactWindow.enabledKey: false])
        XCTAssertEqual(check(off, sessionModels: ["claude-opus-5-6"]), .enough)
    }

    func testNoKeyAndNoVariableIsSmall() {
        let fake = FakePluginWorld()
        userFile(fake, ["model": "opus"])

        XCTAssertEqual(check(fake), .small(models: []))
        XCTAssertEqual(check(FakePluginWorld()), .small(models: []))
    }

    func testAutoOr400kInEitherFormIsSmall() {
        for value in ["auto", 400_000, "400k"] as [Any] {
            let fake = FakePluginWorld()
            userFile(fake, [AutoCompactWindow.key: value])

            XCTAssertEqual(check(fake), .small(models: []), "\(value)")
        }
    }

    func testTheVariableAt1MIsEnoughWithoutAnyFile() {
        let fake = FakePluginWorld()
        fake.environment[AutoCompactWindow.variable] = "1M"

        XCTAssertEqual(check(fake), .enough)
    }

    func testTheVariableAt400kWinsOverAFileAt1M() {
        let fake = FakePluginWorld()
        fake.environment[AutoCompactWindow.variable] = "400k"
        userFile(fake, [AutoCompactWindow.key: 1_000_000])

        XCTAssertEqual(check(fake), .small(models: []))
    }

    func testTheVariableUnder1MIsEnoughWhenTheSettingsTurnCompactionOff() {
        let fake = FakePluginWorld()
        fake.environment[AutoCompactWindow.variable] = "500k"
        userFile(fake, [AutoCompactWindow.enabledKey: false])

        XCTAssertEqual(check(fake), .enough)
    }

    func testAnUnusableVariableIsSkipped() {
        for value in ["50k", "lots"] {
            let fake = FakePluginWorld()
            fake.environment[AutoCompactWindow.variable] = value
            userFile(fake, [AutoCompactWindow.key: "1M"])

            XCTAssertEqual(check(fake), .enough, value)
        }
    }

    func testALaterManagedFileReplacesTheManagedFileBeforeIt() {
        let fake = FakePluginWorld()
        fake.files[AutoCompactWindow.managedFile] = json([AutoCompactWindow.key: 1_000_000])
        fake.folders[dropIns] = ["b.json", "a.json", "notes.txt"]
        fake.files[dropIns + "/a.json"] = json([AutoCompactWindow.key: 1_000_000])
        fake.files[dropIns + "/b.json"] = json([AutoCompactWindow.key: 400_000])
        fake.files[dropIns + "/notes.txt"] = .unreadable("never read")

        XCTAssertEqual(check(fake), .small(models: []))
    }

    func testAManagedWindowWinsOverTheUserOne() {
        let fake = FakePluginWorld()
        fake.files[AutoCompactWindow.managedFile] = json([AutoCompactWindow.key: "auto"])
        userFile(fake, [AutoCompactWindow.key: 1_000_000])

        XCTAssertEqual(check(fake), .small(models: []))
    }

    func testAManagedSharedWindowOf400kWinsOverAUserModelEntryOf1M() {
        let fake = FakePluginWorld()
        fake.files[AutoCompactWindow.managedFile] = json([AutoCompactWindow.key: 400_000])
        userFile(fake, model("claude-opus-5-5", "1M"))

        XCTAssertEqual(check(fake), .small(models: []))
    }

    func testAManagedModelEntryWinsOverTheUserEntryOfTheSameModel() {
        let fake = FakePluginWorld()
        fake.files[AutoCompactWindow.managedFile] = json(model("claude-opus-5-5", 400_000))
        userFile(fake, model("claude-opus-5-5", 1_000_000))

        XCTAssertEqual(check(fake), .small(models: []))
    }

    func testABrokenOrUnreadableFileIsAWarningWithItsReason() {
        let fake = FakePluginWorld()
        fake.files[FakePluginWorld.settings] = .read(Data("{ not json".utf8))
        let unreadable = FakePluginWorld()
        unreadable.files[AutoCompactWindow.managedFile] = .unreadable("Permission denied")
        userFile(unreadable, [AutoCompactWindow.key: 1_000_000])

        XCTAssertEqual(check(fake), .unreadable(file: FakePluginWorld.settings, reason: "it is not a JSON object"))
        XCTAssertEqual(check(unreadable), .unreadable(file: AutoCompactWindow.managedFile, reason: "Permission denied"))
    }

    func testTheUserFileComesFromTheConfigFolderOfHats() {
        let fake = FakePluginWorld()
        fake.environment[CLIState.configDirVariable] = "/elsewhere/claude"
        fake.files["/elsewhere/claude/settings.json"] = json([AutoCompactWindow.key: 1_000_000])

        XCTAssertEqual(check(fake), .enough)
    }

    func testCompactionTurnedOffInASettingsFileIsEnough() {
        let fake = FakePluginWorld()
        userFile(fake, [AutoCompactWindow.enabledKey: false, AutoCompactWindow.key: 400_000])

        XCTAssertEqual(check(fake), .enough)
    }

    func testCompactionTurnedOnInAManagedFileWinsOverTheUserTurningItOff() {
        let fake = FakePluginWorld()
        fake.files[AutoCompactWindow.managedFile] = json([AutoCompactWindow.enabledKey: true])
        userFile(fake, [AutoCompactWindow.enabledKey: false])

        XCTAssertEqual(check(fake), .small(models: []))
    }

    func testTheVariableInTheEnvBlockOfASettingsFileDecidesLikeTheProcessVariable() {
        let small = FakePluginWorld()
        userFile(small, [
            AutoCompactWindow.envKey: [AutoCompactWindow.variable: "400k"],
            AutoCompactWindow.key: 1_000_000,
        ])
        let enough = FakePluginWorld()
        enough.files[AutoCompactWindow.managedFile] = json([AutoCompactWindow.envKey: [AutoCompactWindow.variable: "1M"]])
        userFile(enough, [AutoCompactWindow.envKey: [AutoCompactWindow.variable: "400k"]])
        let unusable = FakePluginWorld()
        userFile(unusable, [AutoCompactWindow.envKey: [AutoCompactWindow.variable: "50k"], AutoCompactWindow.key: "1M"])

        XCTAssertEqual(check(small), .small(models: []))
        XCTAssertEqual(check(enough), .enough)
        XCTAssertEqual(check(unusable), .enough)
    }

    func testHiddenDropInsAndFoldersNamedJsonAreSkipped() {
        let fake = FakePluginWorld()
        fake.files[AutoCompactWindow.managedFile] = json([AutoCompactWindow.key: 1_000_000])
        fake.folders[dropIns] = [".hidden.json", "folder.json"]
        fake.files[dropIns + "/.hidden.json"] = json([AutoCompactWindow.key: 400_000])
        fake.directories.insert(dropIns + "/folder.json")
        fake.files[dropIns + "/folder.json"] = .unreadable("it is not a regular file")

        XCTAssertEqual(check(fake), .enough)
    }

    func testTokensAreANumberOrAStringWithKOrM() {
        XCTAssertEqual(AutoCompactWindow.parseTokens(1_000_000), 1_000_000)
        XCTAssertEqual(AutoCompactWindow.parseTokens("1M"), 1_000_000)
        XCTAssertEqual(AutoCompactWindow.parseTokens("400k"), 400_000)
        XCTAssertEqual(AutoCompactWindow.parseTokens("1.5M"), 1_500_000)
        XCTAssertEqual(AutoCompactWindow.parseTokens("1000000"), 1_000_000)
        XCTAssertEqual(AutoCompactWindow.parseTokens("auto"), 0)
        XCTAssertNil(AutoCompactWindow.parseTokens(true))
        XCTAssertNil(AutoCompactWindow.parseTokens("big"))
        XCTAssertNil(AutoCompactWindow.parseTokens("-1M"))
    }

    func testThePanelWarnsOnlyWhenTheWindowIsNotEnough() {
        XCTAssertNil(HatsCopy.getAutoCompactWindowWarning(nil))
        XCTAssertNil(HatsCopy.getAutoCompactWindowWarning(.enough))
        let small = HatsCopy.getAutoCompactWindowWarning(.small(models: [])) ?? ""
        let named = HatsCopy.getAutoCompactWindowWarning(.small(models: ["claude-a", "claude-b"])) ?? ""
        let broken = HatsCopy.getAutoCompactWindowWarning(.unreadable(file: "/x.json", reason: "bad")) ?? ""

        XCTAssertTrue(small.contains("/autocompact 1000000"))
        XCTAssertTrue(small.contains("about 967k"))
        XCTAssertFalse(small.contains("1 000 000"))
        XCTAssertTrue(small.contains("not a project's .claude/settings*.json"))
        XCTAssertTrue(named.contains("not set for claude-a, claude-b. "))
        XCTAssertTrue(named.contains("/autocompact 1000000 in a session on each model named here"))
        XCTAssertTrue(named.contains("and sessions on it skip them"))
        XCTAssertTrue(small.contains("and Claude sessions skip them"))
        XCTAssertTrue(broken.contains("/x.json: bad"))
        XCTAssertFalse(broken.contains("compacts a session before"))
        XCTAssertTrue(broken.contains("not a project's .claude/settings*.json"))
    }
}
