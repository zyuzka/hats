import Foundation

extension HatsCopy {
    static let keepNotesLabel = "Keep resume notes"
    static let neverRemoveNotes = "Never remove"
    static let keepNotesDays = "days"
    private static let codexNotesMayGoEarlier =
        "Codex notes are in the temporary folder, and macOS may delete them earlier."
    private static let whatIsKept =
        "Claude notes that stay: one never saved, one an open session is known to use, one named in MEMORY.md, "
            + "one changed after its last save, and every note made before Hats could remove them. Codex notes go "
            + "by age alone, except the note of the current session. "

    static func getKeepNotesNote(days: Int?) -> String {
        guard let days else {
            return "The plugins remove no resume notes; the list of saved sessions shows the last "
                + "30 days. " + codexNotesMayGoEarlier
        }

        return "A resume note not saved or changed for \(days) days is removed: a Claude note when a session starts, "
            + "a Codex note when a Codex turn ends. " + whatIsKept + codexNotesMayGoEarlier
    }

    static func getKeepNotesFailures(_ snapshot: HatsSnapshot) -> [String] {
        let written = snapshot.thresholdsNotWritten.map {
            "Hats could not write this setting for the plugins: \($0). They go by the value written earlier; "
                + "without one, Claude notes are not removed and Codex notes are removed after 30 days."
        }
        let saved = snapshot.settingsNotSaved.map {
            "Hats could not save its settings: \($0). After a restart the earlier number of days may come back."
        }

        return [written, saved].compactMap { $0 }
    }
}
