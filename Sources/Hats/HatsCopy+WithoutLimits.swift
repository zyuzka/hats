import Foundation

extension HatsCopy {
    static let hatHasNoLimits = "no 5-hour or weekly limit — this account may be charged for what it uses"

    static func getOthersWithoutLimits(_ hats: [HatWithoutLimits]) -> String {
        [
            getWithoutLimits(hats.filter { !$0.needsSignIn }, needSigningIn: false),
            getWithoutLimits(hats.filter(\.needsSignIn), needSigningIn: true),
        ].compactMap { $0 }.joined(separator: " ")
    }

    static func getCannotReadTheUsageOfAHatPutOnByHand(_ hat: String) -> (String, String) {
        ("Can't read usage",
         "Hats can't read \(hat)'s usage. You put this hat on yourself, so it stays on, and Hats can't see "
            + "when its limit reaches 100%.")
    }

    private static func getWithoutLimits(_ hats: [HatWithoutLimits], needSigningIn: Bool) -> String? {
        let titles = hats.map(\.title)
        guard let last = titles.last else { return nil }
        guard titles.count > 1 else {
            return "\(last) has no 5-hour or weekly limit and may be charged for what it uses, "
                + "so Hats does not put it on by itself. "
                + (needSigningIn ? "It also needs signing in." : "You can put it on yourself.")
        }

        return "\(titles.dropLast().joined(separator: ", ")) and \(last) have no 5-hour or "
            + "weekly limit and may be charged for what they use, so Hats does not put them on by itself. "
            + (needSigningIn ? "They also need signing in." : "You can put one on yourself.")
    }
}
