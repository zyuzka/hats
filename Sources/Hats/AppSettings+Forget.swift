import Foundation

extension AppSettings {
    mutating func startTheCodexSwitchBack(whileChanging changing: String?) -> AutoSwitchRecord? {
        guard changing == nil, let record = codexAutoSwitchRecord else { return nil }
        codexAutoSwitchRecord?.seenInPopover = false

        return record
    }

    mutating func forgetInTheSwitches(_ id: String) {
        autoSwitch.order.removeAll { $0 == id }
        codexAutoSwitch.order.removeAll { $0 == id }
        codexAllowedPairs.forget(id)
        toldLoginEnds?.forget(id)
        if handWorn?.hat == id { handWorn = nil }
        if codexHandWorn?.hat == id { codexHandWorn = nil }
        if wornLogin?.hat == id { wornLogin = nil }
        if let record = autoSwitchRecord, record.from == id || record.to == id { autoSwitchRecord = nil }
        if let record = codexAutoSwitchRecord, record.from == id || record.to == id { codexAutoSwitchRecord = nil }
    }
}
