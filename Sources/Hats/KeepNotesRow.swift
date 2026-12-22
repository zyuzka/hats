import SwiftUI

struct KeepNotesRow: View {
    @ObservedObject var model: HatsModel
    @ObservedObject var drafts: SettingsDrafts

    private var settings: AppSettings { model.snapshot.settings }
    private var days: Int? { settings.contextThresholds.keepNotesDays }
    private var state: SettingsFieldState { drafts.getState(.keepNotes, in: settings) }

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 8) {
                Text(HatsCopy.keepNotesLabel).font(.system(size: 13))
                if days != nil { field }
                Spacer()
                Toggle(HatsCopy.neverRemoveNotes, isOn: Binding(
                    get: { days == nil },
                    set: { isOn in setRemoving(!isOn) }
                ))
                .font(.system(size: 13))
            }
            .controlSize(.small)
            if let reason = state.reason { warning(reason) }
            if let failure = model.snapshot.thresholdsNotWritten { warning(HatsCopy.getKeepNotesFailure(failure)) }
            Text(HatsCopy.getKeepNotesNote(days: days))
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var field: some View {
        HStack(spacing: 4) {
            DigitField(
                text: state.text,
                placeholder: String(ContextThresholds.defaultKeepNotesDays),
                label: HatsCopy.keepNotesLabel,
                change: {
                    drafts.setText(
                        $0,
                        of: .keepNotes,
                        in: settings
                    )
                },
                submit: { drafts.apply(.keepNotes, model) },
                cancel: { drafts.reset(.keepNotes) }
            )
            .frame(width: 50)
            Text(HatsCopy.keepNotesDays).font(.system(size: 13))
        }
    }

    private func warning(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 11))
            .foregroundStyle(Color.orange)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func setRemoving(_ isRemoving: Bool) {
        var next = settings.contextThresholds
        next.setKeepNotes(isRemoving: isRemoving)
        model.actions?.updateContextThresholds(next)
    }
}
