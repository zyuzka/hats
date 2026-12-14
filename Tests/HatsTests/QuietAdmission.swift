import Foundation
@testable import Hats

extension CodexGatewayQuiet {
    func findAdmittedFlight(released: @escaping (CodexGatewayFlight) -> Void = { _ in }) -> CodexGatewayFlight? {
        let now = Locked<CodexGatewayFlight?>(nil)
        let isAsking = Locked(true)
        admit { flight in
            guard isAsking.value else { return { released(flight) } }
            now.value = flight
            return {}
        }
        isAsking.value = false

        return now.value
    }
}

extension CodexDesk {
    func findWornRenewal(_ hat: CodexTicket, refused: String? = nil) -> CodexWornRenewal? {
        let outcome = Locked<CodexWornRenewal?>(nil)
        let answered = DispatchSemaphore(value: 0)
        renewWorn(hat, refused: refused) { renewal in
            outcome.value = renewal
            answered.signal()
        }
        _ = answered.wait(timeout: .now() + 5)

        return outcome.value
    }
}
