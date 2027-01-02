import Foundation

struct SeenCredentials {
    static let noticedWithin: TimeInterval = 3

    private var accounts: RecentValues
    private var lastOfSession: RecentValues
    private var lastChange: (credential: String, at: Date)?

    init(limit: Int) {
        accounts = RecentValues(limit: limit)
        lastOfSession = RecentValues(limit: limit)
    }

    mutating func noteBeforeAnySwitch(_ credential: String, session: String, account: String?, at now: Date) {
        guard !isOfTheWornAccount(credential, session: session, account: account, at: now) else { return }
        accounts[credential] = account
    }

    mutating func isOfTheWornAccount(
        _ credential: String,
        session: String,
        account: String?,
        at now: Date
    ) -> Bool {
        defer { lastOfSession[session] = credential }
        if let known = accounts[credential] { return known == account }
        guard session != GatewayRefusal.unidentifiedSession,
              let last = lastOfSession[session], last != credential else { return false }
        accounts[credential] = account
        if accounts[last] == account { lastChange = (credential, now) }

        return true
    }

    mutating func noteTheSwitch(to account: String, at now: Date) {
        defer { lastChange = nil }
        guard let lastChange, now.timeIntervalSince(lastChange.at) <= Self.noticedWithin else { return }
        accounts[lastChange.credential] = account
    }
}

struct RecentValues {
    private let limit: Int
    private var values: [String: String] = [:]
    private var order: [String] = []

    init(limit: Int) { self.limit = limit }

    subscript(key: String) -> String? {
        get { values[key] }
        set {
            guard values[key] != newValue else { return }
            order.removeAll { $0 == key }
            values[key] = newValue
            guard newValue != nil else { return }
            order.append(key)
            while order.count > limit { values[order.removeFirst()] = nil }
        }
    }
}
