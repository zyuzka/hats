import Foundation

extension CodexDesk {
    func whenQuiet(_ writer: CodexQuietWriter, isOnTheQueue: Bool, _ body: @escaping (CodexHush?) -> Void) {
        guard let quiet = world.quietDoor?.quiet else {
            if isOnTheQueue { return body(nil) }
            return world.run { body(nil) }
        }
        quiet.hush(writer) { [world] hush in
            world.run {
                body(hush)
                hush.settle()
            }
        }
    }

    func renewWorn(_ hat: CodexTicket, refused: String?, then: @escaping (CodexWornRenewal) -> Void) {
        switch renewWornUpToTheWrite(hat, refused: refused) {
        case .settled(let outcome):
            then(outcome)
        case .write(let data, let old):
            whenQuiet(.renew, isOnTheQueue: true) { [self] hush in
                then(writeWorn(data, for: hat, replacing: old, hush: hush))
            }
        }
    }
}
