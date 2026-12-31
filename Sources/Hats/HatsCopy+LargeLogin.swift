import Foundation

extension HatsCopy {
    static let previousLoginNotPutBack = "Hats could not finish the change of hats"

    static let loginTooLargeToPutOn = "its login is too large to put on"

    static func skippedForItsSize(_ size: LiveLoginTooLarge) -> String {
        "auto-switch skips this hat — \(loginTooLargeToPutOn) (\(size.loginBytes) bytes); log in to it in "
            + "Claude Code, then type /mcp there and remove the logins of the servers you do not need"
    }
}
