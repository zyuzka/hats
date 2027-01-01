@testable import Hats
import Security
import XCTest

final class KeychainWindowsTests: XCTestCase {
    private let windows: KeychainWindows = LoginKeychainWindows()

    func testACallIsMadeWithoutWindowsAndTheEarlierSettingComesBack() {
        let first = windows.isAllowed()
        defer { windows.setAllowed(first ?? true) }
        for isAllowed in [true, false] {
            windows.setAllowed(isAllowed)
            var during: Bool?
            XCTAssertEqual(Keychain.withoutInteraction {
                during = windows.isAllowed()
                return errSecItemNotFound
            }, errSecItemNotFound)

            XCTAssertEqual(during, false)
            XCTAssertEqual(windows.isAllowed(), isAllowed)
        }
    }

    func testAQueryOfHatsNeverAsksThePerson() {
        XCTAssertTrue(Keychain.createSilentContext().interactionNotAllowed)
    }
}
