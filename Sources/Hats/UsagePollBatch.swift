import Foundation

struct LiveCredential: Equatable {
    let hat: String
    let fingerprint: String
}

struct LastPoll: Equatable {
    let at: Date
    let liveSlot: String?
}

struct UsagePollBatch {
    var readings: [String: UsageReading] = [:]
    var readAt: [String: Date] = [:]
    var troubles: [String: UsageTrouble] = [:]
    var refused: Set<String> = []
    var refusedWhileParked: Set<String> = []
    var waiting: Set<String> = []
    var renewals: [String: RenewedLogin] = [:]
    var liveCredential: LiveCredential?
    var liveSlot: String?
    var logins: [String: SeenLogin] = [:]
    var unread: Set<String> = []
    var answeredSlots: Set<String> = []
    var unansweredSlots: Set<String> = []

    mutating func record(_ outcome: UsageFetch, for id: String, isWearing: Bool) {
        if let reading = outcome.reading { readings[id] = reading }
        if let trouble = outcome.trouble { troubles[id] = .fetchFailed(trouble) }
        if outcome.refusedAuthorization {
            if isWearing { refused.insert(id) } else { refusedWhileParked.insert(id) }
        }
        if outcome.needsAWait { waiting.insert(id) }
    }

    mutating func recordUnread(_ id: String, because error: Error) {
        if !(error is SlotStillWaiting) {
            troubles[id] = error is KeychainUnanswered ? .credentialUnanswered : .credentialUnreadable
        }
        if error is SlotStillWaiting || error is KeychainUnanswered { unread.insert(id) }
    }

    mutating func setLiveCredential(
        from token: String,
        of id: String,
        isWearing: Bool
    ) {
        guard isWearing else { return }
        liveCredential = LiveCredential(hat: id, fingerprint: GatewayCredential.fingerprint(token))
    }
}
