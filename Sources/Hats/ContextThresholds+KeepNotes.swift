import Foundation

extension ContextThresholds {
    static let defaultKeepNotesDays = 90
    static let keepNotesRange = 7...365

    static var keepingEveryNote: ContextThresholds {
        var thresholds = ContextThresholds()
        thresholds.keepNotesDays = nil

        return thresholds
    }

    mutating func setKeepNotes(isRemoving: Bool) {
        guard isRemoving != (keepNotesDays != nil) else { return }
        guard isRemoving else {
            lastKeepNotesDays = keepNotesDays
            keepNotesDays = nil
            return
        }
        keepNotesDays = lastKeepNotesDays ?? Self.defaultKeepNotesDays
        lastKeepNotesDays = nil
    }

    static func findKeepNotesDays(in c: KeyedDecodingContainer<CodingKeys>) -> Int? {
        guard c.contains(.keepNotesDays) else { return defaultKeepNotesDays }

        return findDays(.keepNotesDays, in: c)
    }

    static func findLastKeepNotesDays(in c: KeyedDecodingContainer<CodingKeys>) -> Int? {
        findDays(.lastKeepNotesDays, in: c)
    }

    private static func findDays(_ key: CodingKeys, in c: KeyedDecodingContainer<CodingKeys>) -> Int? {
        guard let days = try? c.decode(Int.self, forKey: key), keepNotesRange.contains(days) else { return nil }

        return days
    }
}

extension AppSettings {
    static var keepingEveryNote: AppSettings {
        var settings = AppSettings()
        settings.contextThresholds = .keepingEveryNote

        return settings
    }

    func findTroubleSaving(to url: URL = AppSettings.defaultURL) -> String? {
        do {
            try save(to: url)
            return nil
        } catch {
            return error.localizedDescription
        }
    }
}
