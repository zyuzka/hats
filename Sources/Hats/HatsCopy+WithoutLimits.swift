import Foundation

extension HatsCopy {
    static let hatHasNoLimits = "no 5-hour or weekly limit — this account may be charged for what it uses"

    static func getOthersWithoutLimits(_ hats: [HatWithoutLimits]) -> String {
        let titles = hats.map(\.title)
        guard titles.count > 1 else {
            return "\(titles.joined()) has no 5-hour or weekly limit and may be charged for what it uses, "
                + "so Hats does not put it on by itself. You can put it on yourself."
        }

        return "\(titles.dropLast().joined(separator: ", ")) and \(titles[titles.count - 1]) have no 5-hour or "
            + "weekly limit and may be charged for what they use, so Hats does not put them on by itself. "
            + "You can put one on yourself."
    }
}
