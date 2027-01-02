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
                Toggle(HatsCopy.neverRemoveNotes, isOn: Self.getNeverRemove(model))
                .font(.system(size: 13))
            }
            .controlSize(.small)
            if let reason = state.reason { warning(reason) }
            ForEach(HatsCopy.getKeepNotesFailures(model.snapshot), id: \.self) { warning($0) }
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
            .foregroundStyle(Color.warning)
            .fixedSize(horizontal: false, vertical: true)
    }

    static func getNeverRemove(_ model: HatsModel) -> Binding<Bool> {
        Binding(
            get: { model.snapshot.settings.contextThresholds.keepNotesDays == nil },
            set: { isOn in
                var next = model.snapshot.settings.contextThresholds
                next.setKeepNotes(isRemoving: !isOn)
                model.actions?.updateContextThresholds(next)
            }
        )
    }
}
