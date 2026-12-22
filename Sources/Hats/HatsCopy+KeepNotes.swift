import Foundation

extension HatsCopy {
    static let keepNotesLabel = "Keep resume notes"
    static let neverRemoveNotes = "Never remove"
    static let keepNotesDays = "days"
    private static let codexNotesMayGoEarlier =
        "Codex notes are in the temporary folder, and macOS may delete them earlier."

    static func getKeepNotesNote(days: Int?) -> String {
        guard let days else {
            return "The plugins remove no resume notes; the list of saved sessions shows the last "
                + "30 days. " + codexNotesMayGoEarlier
        }

        return "A resume note not saved or changed for \(days) days is removed when a session starts. Kept: a note "
            + "an open session uses, one named in MEMORY.md, one changed after its last save, and every note made "
            + "before this version. " + codexNotesMayGoEarlier
    }

    static func getKeepNotesFailure(_ reason: String) -> String {
        "Hats could not write this setting for the plugins: \(reason). They still go by the value written before."
    }
}
