import Foundation

final class EarlierHatLogin {
    typealias Keeping = (
        _ login: Data,
        _ identity: LiveIdentity,
        _ done: @escaping (_ isKept: Result<Bool, Error>) -> Void
    ) -> Void

    private let hat: Account
    private let keep: Keeping
    private let journaling: (String, [String: String]) -> Void
    private var settled: Data?
    private var isKeeping = false
    private var told: [String: String]?

    init(
        of hat: Account,
        journaling: @escaping (String, [String: String]) -> Void,
        keeping keep: @escaping Keeping
    ) {
        self.hat = hat
        self.journaling = journaling
        self.keep = keep
    }

    func see(_ reading: LoginWatchReading) {
        guard !isKeeping, case .holding(let login) = reading.slot, login != settled,
              LiveLoginState.of(login).isHolding else { return }
        let owner = CredentialPayload(raw: login).owner
        guard ClaudeOwner.compare(owner, .of(hat.identity)) != .another else {
            settled = login
            return
        }
        isKeeping = true
        keep(login, reading.identity) { [self] result in
            isKeeping = false
            settle(login, by: result)
        }
    }

    private func settle(_ login: Data, by result: Result<Bool, Error>) {
        var line = ["hat": hat.shortNumber, "live": Journal.fingerprint(login)]
        switch result {
        case .success(let isKept):
            settled = login
            if isKept { journaling("signIn.renewalKept", line) }
        case .failure(is SignInNoLongerWanted):
            return
        case .failure(let error):
            line["reason"] = error.localizedDescription
            guard line != told else { return }
            told = line
            journaling("signIn.renewalNotKept", line)
        }
    }
}
