import Foundation

struct LiveLoginTooLarge: LocalizedError, Equatable {
    let loginBytes: Int
    let commandBytes: Int

    var errorDescription: String? {
        "the login is \(loginBytes) bytes, so the command that writes it is \(commandBytes) bytes, and Hats sends "
            + "at most \(Keychain.interactiveCommandLimit). A login grows when Claude Code keeps the logins of "
            + "MCP servers in it"
    }
}

struct HatLoginTooLarge: LocalizedError {
    let hat: String
    let size: LiveLoginTooLarge

    var errorDescription: String? {
        "\(hat) was not put on: \(size.localizedDescription). The live login and the account name are as before. "
            + "To use \(hat), log in to it in Claude Code, then type /mcp there and remove the logins of the "
            + "servers you do not need."
    }
}

struct PreviousLoginTooLarge: LocalizedError {
    let hat: String
    let isHatLive: Bool
    let owner: String?
    let stateFile: String
    let cause: String
    let size: LiveLoginTooLarge

    var errorDescription: String? {
        "switching to \(hat) failed, and the previous login could not be put back: "
            + "\(size.localizedDescription). \(whereThePreviousIs) \(whatIsLive)"
    }

    private var whereThePreviousIs: String {
        owner.map { "The previous login is not lost: Hats keeps it with the hat \($0)." }
            ?? "Hats has no copy of the previous login. Log in to that account again when you need it."
    }

    private var reason: String { cause.hasSuffix(".") ? String(cause.dropLast()) : cause }

    private var whatIsLive: String {
        isHatLive
            ? "The login of \(hat) is live now, but Hats did not write its account name to \(stateFile), so the "
                + "previous name may still be there. The reason: \(reason). Put that right first. Then put on "
                + "\(hat) again, or log in to it in Claude Code."
            : "No login is live now. The reason: \(reason). Put on \(hat) again, or log in to the account you want."
    }
}
