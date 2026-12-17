import SwiftUI

extension ContextThresholdsPanel {
    var codexContinue: some View {
        VStack(alignment: .leading, spacing: 6) {
            Toggle(HatsCopy.continueCodex, isOn: Binding(
                get: { model.snapshot.settings.continuesCodexAfterCompaction },
                set: { isOn in model.actions?.setCodexContinue(isOn) }
            ))
            .font(.system(size: 13))
            .disabled(thresholds.savePercent == nil || thresholds.warnPercent == nil)
            if thresholds.savePercent == nil || thresholds.warnPercent == nil {
                Text(HatsCopy.continueCodexNeedsThresholds)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }
            Text(HatsCopy.continueCodexNote)
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}
