import Foundation

extension DispatchTime {
    var millisecondsLeft: Int {
        let now = DispatchTime.now().uptimeNanoseconds
        guard uptimeNanoseconds > now else { return 0 }

        return Int((uptimeNanoseconds - now) / 1_000_000)
    }
}
