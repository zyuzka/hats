import Foundation

final class EarlierHatLogin {
    static let longestPause: TimeInterval = 30

    typealias Keeping = (
        _ login: Data,
        _ identity: LiveIdentity,
        _ done: @escaping (_ outcome: Result<RenewalOutcome, Error>) -> Void
    ) -> Void

    private let hat: Account
    private let keep: Keeping
    private let journaling: (String, [String: String]) -> Void
    private var settled: Data?
    private var isKeeping = false
    private var told: [String: String]?
    private var unanswered: (login: Data, times: Int, at: Date)?
    private let now: () -> Date

    init(
        of hat: Account,
        now: @escaping () -> Date = Date.init,
        journaling: @escaping (String, [String: String]) -> Void,
        keeping keep: @escaping Keeping
    ) {
        self.hat = hat
        self.now = now
        self.journaling = journaling
        self.keep = keep
    }

    func see(_ reading: LoginWatchReading) {
        guard !isKeeping, case .holding(let login) = reading.slot, login != settled,
              LiveLoginState.of(login).isHolding, !isResting(login) else { return }
        isKeeping = true
        keep(login, reading.identity) { [self] result in
            isKeeping = false
            settle(login, by: result)
        }
    }

    static func getPause(after times: Int) -> TimeInterval { min(pow(2, Double(times - 1)), longestPause) }

    private func isResting(_ login: Data) -> Bool {
        guard let unanswered, unanswered.login == login else { return false }

        return now() < unanswered.at.addingTimeInterval(Self.getPause(after: unanswered.times))
    }

    private func settle(_ login: Data, by result: Result<RenewalOutcome, Error>) {
        var line = ["hat": hat.shortNumber, "live": Journal.fingerprint(login)]
        switch result {
        case .success(let outcome):
            settled = login
            line["outcome"] = outcome.rawValue
            journaling("signIn.renewalSettled", line)
        case .failure(is SignInNoLongerWanted):
            return
        case .failure(let error):
            if error is OwnerNotTold {
                unanswered = (login, unanswered?.login == login ? (unanswered?.times ?? 0) + 1 : 1, now())
            }
            line["reason"] = error.localizedDescription
            guard line != told else { return }
            told = line
            journaling("signIn.renewalNotKept", line)
        }
    }
}
