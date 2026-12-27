import Foundation
@testable import Hats

final class FakeKeychain {
    var contents: [String: Data]
    let silence = KeychainSilence()
    var clock: () -> Date = Date.init
    var silentReads: Set<String> = []
    var cleanUps: [String] = []
    var unwritable: [String: Error] = [:]
    var readFailures: Set<String> = []
    var failReadsAfter: Int?
    var writeFailures: Set<String> = []
    var silentWriteLeaves: [String: Data] = [:]
    var deleteFailures: Set<String> = []
    var swallowsWrites = false
    var swallowsDeletes = false
    var listFailure: Error?

    var reads: [String] = []
    var writes: [(service: String, data: Data)] = []
    var deletes: [String] = []

    private var readCounts: [String: Int] = [:]

    init(_ contents: [String: Data] = [:]) { self.contents = contents }

    func world() -> KeychainWorld {
        KeychainWorld(
            read: { [self] service in try self.reading(service) },
            write: { [self] service, data in try self.writing(service, data) },
            delete: { [self] service in try self.deleting(service) },
            parkedAccountIDs: { [self] in try self.listing() },
            codexParkedAccountIDs: { [self] in try self.listing(prefixes: [Slot.codexParked("")]) },
            cleanUp: { [self] in self.cleanUps.append($0) },
            prepareToWrite: { [self] in if let refusal = self.unwritable[$0] { throw refusal } },
            silence: silence
        )
    }

    private func reading(_ service: String) throws -> Data? {
        reads.append(service)
        if silentReads.contains(service) {
            silence.noteSilence(
                of: service,
                during: .read,
                startedAt: clock()
            )
            throw KeychainUnanswered(operation: "read \(service)", seconds: 60)
        }
        silence.noteAnswer(
            of: service,
            to: .read,
            at: clock()
        )
        if readFailures.contains(service) {
            throw KeychainError(operation: "read \(service)", detail: "interaction not allowed")
        }
        readCounts[service, default: 0] += 1
        if let after = failReadsAfter, readCounts[service, default: 0] > after {
            throw KeychainError(operation: "read \(service)", detail: "interaction not allowed")
        }

        return contents[service]
    }

    private func writing(_ service: String, _ data: Data) throws {
        writes.append((service, data))
        if writeFailures.contains(service) {
            throw KeychainError(operation: "write \(service)", detail: "the keychain is locked")
        }
        if let left = silentWriteLeaves.removeValue(forKey: service) {
            contents[service] = left
            throw KeychainUnanswered(operation: "write \(service)", seconds: 60)
        }
        guard !swallowsWrites else { return }
        contents[service] = data
    }

    private func deleting(_ service: String) throws {
        deletes.append(service)
        if deleteFailures.contains(service) {
            throw KeychainError(operation: "delete \(service)", detail: "the keychain is locked")
        }
        guard !swallowsDeletes else { return }
        contents.removeValue(forKey: service)
    }

    private func listing(prefixes: [String] = [Slot.parked(""), Slot.legacyParked("")]) throws -> [String] {
        if let listFailure { throw listFailure }
        var ids: Set<String> = []
        for service in contents.keys {
            guard let prefix = prefixes.first(where: { service.hasPrefix($0) }) else { continue }
            let id = String(service.dropFirst(prefix.count))
            if !id.isEmpty { ids.insert(id) }
        }

        return Array(ids)
    }
}
