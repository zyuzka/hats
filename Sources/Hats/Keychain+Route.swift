import Foundation

extension Keychain {
    static func read(
        service: String,
        account: String,
        readOwn: (String, String) -> OwnRead = { readOwnItem(service: $0, account: $1) },
        find: ([String]) -> Result = { run($0) },
        rename: (String, String, String) -> OSStatus = { renameOwnItem(from: $0, to: $1, account: $2) },
        silence: KeychainSilence = .shared
    ) throws -> Data? {
        func findIt() throws -> Data? {
            try findValue(
                service: service,
                account: account,
                find: find,
                silence: silence
            )
        }
        guard route(for: service) == .hatsOwned else { return try findIt() }
        func findOwn() throws -> Data? { try findIt().map(getLogin(storedAs:)) }
        func look() -> OwnRead {
            ownItemLock.lock()
            defer { ownItemLock.unlock() }
            let own = readOwn(service, account)
            guard own == .missing, let recovered = recoverStagedItem(
                service: service,
                account: account,
                readOwn: readOwn,
                rename: rename
            ) else { return own }

            return .found(recovered.data)
        }
        var own = look()
        if case .refused = own {
            if let value = try findOwn() { return value }
            own = look()
        }
        if case .refused = own { return nil }
        silence.noteAnswer(
            of: service,
            to: .read,
            at: Date()
        )
        guard case .found(let data) = own else { return nil }

        return getLogin(storedAs: data)
    }

    private static func findValue(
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
        own: (String, String, Data) throws -> Void = { try writeOwnItem(service: $0, account: $1, data: $2) },
        live: (String, String, Data) throws -> Void = { try writeLiveItem(service: $0, account: $1, data: $2) }
    ) throws {
        switch route(for: service) {
        case .hatsOwned: try own(service, account, data)
        case .claudeCodeLive: try live(service, account, data)
        }
    }
}
