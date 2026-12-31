import Foundation

extension CLIState {
    static let accountScopedCacheKeys = [
        "cachedUsageUtilization",
        "cachedExtraUsageDisabledReason",
        "claudeMaxTier",
        "hasAvailableSubscription",
        "hasAvailableMaxSubscription",
        "recommendedSubscription",
        "orgModelDefaultCache",
        "penguinModeOrgEnabled",
        "modelAccessCache",
        "isQualifiedForDataSharing",
        "additionalModelCostsCache",
        "additionalModelOptionsCache",
        "hasOpusPlanDefault",
        "claudeCodeFirstTokenDate",
        "claudeAiMcpEverConnected",
        "subscriptionNoticeCount",
        "maxSubscriptionNoticeCount",
        "subscriptionUpsellShownCount",
    ]

    private static let mostRepeats = 3

    static func writeIdentity(_ identity: CLIIdentity, to url: URL) throws {
        try writeIdentity(identity, to: PrivateFile(url: url.resolvingSymlinksInPath()))
    }

    static func writeIdentity(_ identity: CLIIdentity, to file: PrivateFile) throws {
        for _ in 0...mostRepeats {
            let read = try Data(contentsOf: file.url)
            do {
                return try file.replace(with: put(identity, in: read, of: file.url), onlyOver: read)
            } catch PrivateFileError.changedMeanwhile {
                continue
            }
        }
        throw CLIStateError.keepsChanging(file.url.path)
    }

    private static func put(_ identity: CLIIdentity, in data: Data, of file: URL) throws -> Data {
        let accountData = try JSONEncoder().encode(identity.oauthAccount)
        guard var root = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let account = try JSONSerialization.jsonObject(with: accountData) as? [String: Any] else {
            throw CLIStateError.unreadable(file.path)
        }
        root["oauthAccount"] = account
        if let userID = identity.userID {
            root["userID"] = userID
        } else {
            root.removeValue(forKey: "userID")
        }
        for key in accountScopedCacheKeys { root.removeValue(forKey: key) }

        return try JSONSerialization.data(withJSONObject: root, options: [])
    }
}
