import Foundation

extension Keychain {
    static func read(
        service: String,
        account: String,
        items: OwnItems? = nil,
        find: ([String]) -> Result = { run($0) },
        silence: KeychainSilence = .shared
    ) throws -> Data? {
        var asked = service
        if route(for: service) == .hatsOwned {
            let items = items ?? .real(account: account, silence: silence)
            switch lookForOwnItem(service: service, items: items) {
            case .value(let value):
                silence.noteAnswer(
                    of: service,
                    to: .read,
                    at: Date()
                )
                return value
            case .askSecurity(let name): asked = name
            }
        }

        return try findValue(
            service: asked,
            account: account,
            find: find,
            silence: silence
        )
    }

    static func findValue(
        service: String,
        account: String,
        find: ([String]) -> Result,
        silence: KeychainSilence
    ) throws -> Data? {
        let result = ask(
            service,
            for: .read,
            noting: silence
        ) {
            find(["find-generic-password", "-s", service, "-a", account, "-w"])
        }
        if result.status == 44 { return nil }
        guard result.status == 0 else {
            if result.stderr.contains("could not be found") { return nil }
            throw result.createError(in: "read \(service)")
        }
        return storedValue(printed: result.stdout)
    }

    enum Route: Equatable {
        case hatsOwned
        case claudeCodeLive
    }

    static func route(for service: String) -> Route {
        Slot.hatsOwnedPrefixes.contains(where: service.hasPrefix) ? .hatsOwned : .claudeCodeLive
    }

    static func write(
        service: String,
        account: String,
        data: Data,
        own: (String, String, Data) throws -> Void = { service, account, data in
            try writeOwnItem(
                service: service,
                data: data,
                items: .real(account: account, silence: .shared),
                silence: .shared
            )
        },
        live: (String, String, Data) throws -> Void = { try writeLiveItem(service: $0, account: $1, data: $2) }
    ) throws {
        switch route(for: service) {
        case .hatsOwned: try own(service, account, data)
        case .claudeCodeLive: try live(service, account, data)
        }
    }
}
