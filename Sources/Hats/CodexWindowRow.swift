import SwiftUI

struct CodexWindowRow: View {
    @ObservedObject var model: HatsModel
    @ObservedObject var drafts: SettingsDrafts

    private var settings: AppSettings { model.snapshot.settings }
    private var state: SettingsFieldState { drafts.getState(.codexWindow, in: settings) }

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 8) {
                Text(HatsCopy.codexWindowLabel).font(.system(size: 13))
                DigitField(
                    text: state.text,
                    placeholder: String(CodexCompactLimit.defaultWindow),
                    label: HatsCopy.codexWindowLabel,
                    change: {
                        drafts.setText(
                            $0,
                            of: .codexWindow,
                            in: settings
                        )
                    },
                    submit: { drafts.apply(.codexWindow, model) },
                    cancel: { drafts.reset(.codexWindow) }
                )
                .frame(width: 90)
                Text("tokens").font(.system(size: 11)).foregroundStyle(.secondary)
                SettingsInfo(about: HatsCopy.codexWindowLabel, text: HatsCopy.getCodexWindowNote(
                    savePercent: settings.contextThresholds.savePercent,
                    window: settings.codexContextWindow
                ))
            }
            .controlSize(.small)
            if let reason = state.reason {
                Text(reason).font(.system(size: 11)).foregroundStyle(Color.warning)
            }
            if let warning = HatsCopy.getCodexPercentWarning(
                savePercent: settings.contextThresholds.savePercent,
                window: settings.codexContextWindow
            ) {
                SettingsNote(text: warning, isAWarning: true)
            }
            if let warning = HatsCopy.getCodexWindowOverrideWarning(model.snapshot.codexWindowOverrides) {
                Text(warning)
                    .font(.system(size: 11))
                    .foregroundStyle(Color.warning)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}
