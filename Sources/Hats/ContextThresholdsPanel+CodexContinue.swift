import SwiftUI

extension ContextThresholdsPanel {
    var codexContinue: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 5) {
                Toggle(HatsCopy.continueCodex, isOn: Binding(
                    get: { model.snapshot.settings.continuesCodexAfterCompaction },
                    set: { isOn in model.actions?.setCodexContinue(isOn) }
                ))
                .font(.system(size: 13))
                .disabled(thresholds.savePercent == nil || thresholds.warnPercent == nil)
                SettingsInfo(about: HatsCopy.continueCodex, text: HatsCopy.continueCodexNote)
            }
            if thresholds.savePercent == nil || thresholds.warnPercent == nil {
                Text(HatsCopy.continueCodexNeedsThresholds)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }
        }
    }
}
