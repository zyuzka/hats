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
