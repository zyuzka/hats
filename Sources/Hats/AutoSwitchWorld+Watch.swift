import Foundation

extension AutoSwitchWorld {
    static func of(snapshot: HatsSnapshot, watch: AutoSwitchWatch, from call: AutoSwitchCall) -> AutoSwitchWorld {
        var world = of(
            snapshot: snapshot,
            readings: watch.readings,
            missed: watch.missed,
            fresh: watch.freshInTheLastPoll,
            weeklyEverRead: watch.weeklyEverRead,
            roomSeenAt: Dictionary(
                uniqueKeysWithValues: watch.readings.keys.compactMap { id in
                    watch.getRoomSeenAt(id).map { (id, $0) }
                }
            ),
            from: call
        )
        world.isKeychainSilent = watch.isLiveSlotSilent

        return world
    }
}
