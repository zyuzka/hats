import XCTest
@testable import Hats

final class JournalPrivacyTests: XCTestCase {
    private func assertHidden(_ cases: [(String, String)], line: UInt = #line) {
        for (written, expected) in cases {
            let hidden = JournalPrivacy.getHidden(written)
            XCTAssertEqual(hidden, expected, "from \(written)", line: line)
            XCTAssertEqual(JournalPrivacy.getHidden(hidden), expected, "a second pass changes nothing", line: line)
        }
    }

    func testAFieldWithAnAddressKeepsItsFirstLetterAndItsDomain() {
        let line = Journal.line("activate.done", ["target": "anna@example.com"], at: "2026-12-31T10:00:00Z")

        XCTAssertEqual(line, "2026-12-31T10:00:00Z activate.done target=a…@example.com\n")
    }

    func testEveryAddressInATextIsHidden() {
        assertHidden([
            ("anna@ex.com wears bob@ex.org's login", "a…@ex.com wears b…@ex.org's login"),
            ("a@ex.com, b@ex.com; c@ex.com", "a…@ex.com, b…@ex.com; c…@ex.com"),
            ("anna@ex.com,bob@ex.org", "a…@ex.org"),
            ("anna+work@ex.com", "a…@ex.com"),
            ("f@ex.com", "f…@ex.com"),
            ("жанна@пример.укр", "ж…@пример.укр"),
            ("anna@xn--e1afmkfd.xn--p1ai", "a…@xn--e1afmkfd.xn--p1ai"),
            ("o'brien.k@ex.co.uk", "o…@ex.co.uk"),
            ("'anna@ex.com' <anna@ex.com>", "'a…@ex.com' <a…@ex.com>"),
            ("mailto:anna@ex.com.", "m…@ex.com."),
            ("anna@ex.com'bob@ex.com", "a…@ex.com"),
            ("\"anna smith\"@ex.com", "a…@ex.com"),
            ("--@ex.com", "…@ex.com"),
            ("https://x.com/a?login_hint=anna%40ex.com&b=1", "h…%40ex.com&b=1"),
            ("anna%2540ex.com", "a…%2540ex.com"),
            ("/Users/anna@ex.com/Library", "/U…@ex.com/Library"),
        ])
    }

    func testNoMoreThanOneLetterOfAnUnusualNameStaysInAText() {
        let cases = [
            ("anna/@ex.com", "a…@ex.com"),
            ("anna/work@ex.com", "a…@ex.com"),
            ("anna&bob@ex.com", "a…@ex.com"),
            ("anna=bob@ex.com", "a…@ex.com"),
            ("x=anna@ex.com", "x…@ex.com"),
            ("anna@home@ex.com", "a…@ex.com"),
            ("no\"an na\"@ex.com", "n…@ex.com"),
            ("anna/work%40ex.com", "a…%40ex.com"),
            ("anna@ex.com/icon@2x.png", "a…@ex.com/icon@2x.png"),
        ]
        for (address, expected) in cases {
            let line = Journal.line("a.b", ["reason": "Login \(address) failed", "zone": address], at: "now")

            XCTAssertEqual(line, "now a.b reason=Login \(expected) failed zone=\(expected)\n")
            assertHidden([
                (address, expected),
                ("t a.b reason=\(address) failed", "t a.b reason=\(expected) failed"),
                ("t a.b reason=Login \(address) failed", "t a.b reason=Login \(expected) failed"),
                (String(line.dropLast()), String(line.dropLast())),
            ])
        }
    }

    func testAnAddressInAnyFieldOfTheLineIsHidden() {
        let line = Journal.line(
            "activate.rollback",
            [
                "reason": "The login of anna@ex.com is stored under bob@ex.com",
                "slot": "anna@ex.com",
            ],
            at: "now"
        )

        XCTAssertEqual(
            line,
            "now activate.rollback reason=The login of a…@ex.com is stored under b…@ex.com slot=a…@ex.com\n"
        )
    }

    func testAnUnusualAddressInAKnownFieldIsHiddenWhole() {
        for field in JournalPrivacy.addressFields {
            for address in ["anna=@ex.com", "anna/work@ex.com", "anna&bob@ex.com", "\"an na\"@ex.com", "anna@ex@ex.com"] {
                let line = Journal.line("a.b", [field: address, "z": "1"], at: "now")
                XCTAssertEqual(line, "now a.b \(field)=a…@ex.com z=1\n")
            }
            assertHidden([
                ("t a.b \(field)=anna/work@ex.com z=1", "t a.b \(field)=a…@ex.com z=1"),
                ("t a.b \(field)=anna&bob@ex.com", "t a.b \(field)=a…@ex.com"),
                ("t a.b \(field)=anna@exam", "t a.b \(field)=a…@exam"),
            ])
        }
        let nameWithAField = Journal.line("a.b", ["target": "anna b=c@ex.com"], at: "now")
        XCTAssertEqual(nameWithAField, "now a.b target=a…@ex.com\n")
    }

    func testAnAddressThatEndsWithASignBeforeItsDomainIsHiddenInAText() {
        assertHidden([("the login of anna=@ex.com is old", "the login of a…@ex.com is old")])
    }

    func testEveryFieldThatTakesAnAddressInTheSourcesIsKnown() throws {
        let sources = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("Sources/Hats")
        let field = try NSRegularExpression(
            pattern: #""(\w+)": [^",\n]*?(?:\bemail|\.display|\.account|[eE]xpecting|\bexpected|\bstated|"#
                + #"\bstampSays|\bliveEmail|\bowner|\baddress)(?: \?\? "[^"]*")?[,\]]"#
        )
        var found: Set<String> = []
        for file in try FileManager.default.contentsOfDirectory(at: sources, includingPropertiesForKeys: nil)
        where file.pathExtension == "swift" {
            let text = try String(contentsOf: file, encoding: .utf8) as NSString
            for match in field.matches(in: text as String, range: NSRange(location: 0, length: text.length)) {
                found.insert(text.substring(with: match.range(at: 1)))
            }
        }

        XCTAssertTrue(found.isSuperset(of: ["account", "expecting", "owner", "target", "tokenSays"]), "\(found)")
        XCTAssertEqual(found.subtracting(JournalPrivacy.addressFields), [])
    }

    func testANumberOfASessionOrAThreadIsShortWhateverItsForm() {
        assertHidden([
            ("t a.b session=abcdefghijkl z=1", "t a.b session=abcdefgh z=1"),
            ("t a.b thread=thread_0123456789", "t a.b thread=thread_0"),
            ("t a.b session=(unidentified)", "t a.b session=(unidentified)"),
            ("t a.b usage=session=100/100 weekly=22/100", "t a.b usage=session=100/100 weekly=22/100"),
        ])
    }

    func testWhatIsNotAnAddressStaysAsItIs() {
        for text in [
            "apple@2x.png",
            "/a/b/icon@3x.jpeg",
            "hats@hats",
            "/opt/homebrew/Cellar/python@3.12/bin/python",
            "@anthropic-ai/claude-code@2.1.351",
            "/node_modules/@scope/pkg.js",
            "Claude Code-credentials-1a2b3c4d",
            "payload=af63bd4c8601b7df shift=40",
            "@",
            "",
        ] {
            XCTAssertEqual(JournalPrivacy.getHidden(text), text)
        }
    }

    func testAnAddressWhoseDomainStartsLikeAPictureIsHidden() {
        assertHidden([
            ("anna@2x.com", "a…@2x.com"),
            ("anna@2x.png.com", "a…@2x.png.com"),
        ])
    }

    func testALongNumberKeepsItsFirstEightSigns() {
        assertHidden([
            ("slot=Hats parked D0582D9E-1111-2222-3333-444455556666", "slot=Hats parked D0582D9E"),
            ("a=11111111-2222-3333-4444-555555555555 b=x", "a=11111111 b=x"),
        ])
    }

    func testTheNameOfTheOrganizationInAnEarlierLineIsHidden() {
        assertHidden([
            ("identity.fromToken tokenOrg=Some Org, Ltd. tokenSays=- verdict=x",
             "identity.fromToken tokenOrg=hidden tokenSays=- verdict=x"),
            ("identity.fromToken tokenOrg=Two\u{2028}Lines tokenSays=- verdict=x",
             "identity.fromToken tokenOrg=hidden tokenSays=- verdict=x"),
            ("identity.fromToken tokenOrg=- tokenSays=- verdict=x",
             "identity.fromToken tokenOrg=- tokenSays=- verdict=x"),
            ("identity.fromToken tokenOrg=Some Org, L", "identity.fromToken tokenOrg=hidden"),
            ("identity.fromToken tokenOrg=-", "identity.fromToken tokenOrg=-"),
        ])
    }

    func testLongRunsOfSignsDoNotSlowTheJournal() {
        for part in ["a@", "a@b.", "a=", "a\"", "\" ", "%40", "@1.1"] {
            let started = Date()
            _ = JournalPrivacy.getHidden(String(repeating: part, count: 20_000))
            XCTAssertLessThan(Date().timeIntervalSince(started), 2, part)
        }
    }

    func testALongTokenDoesNotSlowTheJournal() {
        let token = String(repeating: "a4", count: 20_000)
        let started = Date()

        XCTAssertEqual(JournalPrivacy.getHidden(token + " 40 anna@ex.com"), token + " 40 a…@ex.com")
        XCTAssertLessThan(Date().timeIntervalSince(started), 2)
    }
}
