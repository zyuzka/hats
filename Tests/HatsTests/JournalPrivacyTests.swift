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
            ("a@ex.com,b@ex.com;c@ex.com", "a…@ex.com,b…@ex.com;c…@ex.com"),
            ("anna+work@ex.com", "a…@ex.com"),
            ("f@ex.com", "f…@ex.com"),
            ("жанна@пример.укр", "ж…@пример.укр"),
            ("anna@xn--e1afmkfd.xn--p1ai", "a…@xn--e1afmkfd.xn--p1ai"),
            ("o'brien.k@ex.co.uk", "o…@ex.co.uk"),
            ("'anna@ex.com' <anna@ex.com>", "'a…@ex.com' <a…@ex.com>"),
            ("mailto:anna@ex.com.", "mailto:a…@ex.com."),
            ("anna@ex.com'bob@ex.com", "a…@e…@ex.com"),
            ("\"anna smith\"@ex.com", "a…@ex.com"),
            ("--@ex.com", "…@ex.com"),
            ("https://x.com/a?login_hint=anna%40ex.com&b=1", "https://x.com/a?login_hint=a…%40ex.com&b=1"),
            ("anna%2540ex.com", "a…%2540ex.com"),
            ("/Users/anna@ex.com/Library", "/Users/a…@ex.com/Library"),
        ])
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
        ])
    }

    func testALongTokenDoesNotSlowTheJournal() {
        let token = String(repeating: "a4", count: 20_000)
        let started = Date()

        XCTAssertEqual(JournalPrivacy.getHidden(token + " 40 anna@ex.com"), token + " 40 a…@ex.com")
        XCTAssertLessThan(Date().timeIntervalSince(started), 2)
    }
}
