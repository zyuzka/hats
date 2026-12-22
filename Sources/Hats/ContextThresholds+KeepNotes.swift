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
        keepNotesDays = isRemoving ? Self.defaultKeepNotesDays : nil
    }

    static func findKeepNotesDays(in c: KeyedDecodingContainer<CodingKeys>) -> Int? {
        guard c.contains(.keepNotesDays) else { return defaultKeepNotesDays }
        guard let days = try? c.decode(Int.self, forKey: .keepNotesDays), keepNotesRange.contains(days) else {
            return nil
        }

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
