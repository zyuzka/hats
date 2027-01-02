import SwiftUI

struct ContextThresholdsPanel: View {
    @ObservedObject var model: HatsModel
    @ObservedObject var drafts: SettingsDrafts

    var thresholds: ContextThresholds { model.snapshot.settings.contextThresholds }

    var body: some View {
        ScrollView {
            ContextPluginRows(model: model).padding(.top, 14)
            content
        }
    }

    private var content: some View {
        VStack(alignment: .leading, spacing: 10) {
            SettingsHeading(title: HatsCopy.contextHeading, info: HatsCopy.contextThresholdsNote)
            threshold(
                HatsCopy.warnAt,
                field: .contextWarn,
                percent: thresholds.warnPercent,
                stepRange: thresholds.getWarnRange(),
                toggle: { next, isOn in next.setWarn(isOn: isOn) },
                step: { next, percent in next.setWarn(percent) }
            )
            threshold(
                HatsCopy.anchorAt,
                field: .contextSave,
                percent: thresholds.savePercent,
                stepRange: thresholds.getSaveRange(),
                toggle: { next, isOn in next.setSave(isOn: isOn) },
                step: { next, percent in next.setSave(percent) }
            )
            afterAnchoring
            if let warning = HatsCopy.getAutoCompactWindowWarning(model.snapshot.autoCompactWindow) {
                SettingsNote(text: warning, isAWarning: true)
            }
            Divider()
            HatLimitSection(model: model, drafts: drafts)
            Divider()
            SettingsAdvanced(summary: HatsCopy.contextAdvanced, needsAttention: needsAttention) {
                drain
                codexContinue
                CodexWindowRow(model: model, drafts: drafts)
                KeepNotesRow(model: model, drafts: drafts)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 14)
    }

    private var needsAttention: Bool {
        let snapshot = model.snapshot
        let hasABadNumber = [SettingsField.codexWindow, .keepNotes].contains {
            drafts.getState($0, in: snapshot.settings).reason != nil
        }

        return hasABadNumber || !HatsCopy.getKeepNotesFailures(snapshot).isEmpty
            || HatsCopy.getCodexWindowOverrideWarning(snapshot.codexWindowOverrides) != nil
            || HatsCopy.getCodexPercentWarning(
                savePercent: thresholds.savePercent,
                window: snapshot.settings.codexContextWindow
            ) != nil
    }

    private func change(_ body: (inout ContextThresholds) -> Void) {
        var next = thresholds
        body(&next)
        model.actions?.updateContextThresholds(next)
    }

    private func threshold(
        _ label: String,
        field: SettingsField,
        percent: Int?,
        stepRange: ClosedRange<Int>,
        toggle: @escaping (inout ContextThresholds, Bool) -> Void,
        step: @escaping (inout ContextThresholds, Int) -> Void
    ) -> some View {
        PercentField(
            label: label,
            field: field,
            percent: percent,
            stepRange: stepRange,
            note: nil,
            model: model,
            drafts: drafts,
            step: { value in change { step(&$0, value) } },
            leading: {
                Toggle(label, isOn: Binding(
                    get: { percent != nil },
                    set: { isOn in change { toggle(&$0, isOn) } }
                ))
                .font(.system(size: 13))
            }
        )
    }

    private var canDrain: Bool { thresholds.canDrain(limits: model.snapshot.settings.limitThresholds) }

    private var drain: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Toggle(HatsCopy.drainBackgroundWork, isOn: Binding(
                    get: { thresholds.drain },
                    set: { isOn in change { $0.drain = isOn } }
                ))
                .font(.system(size: 13))
                .disabled(!canDrain)
                SettingsInfo(about: HatsCopy.drainBackgroundWork, text: HatsCopy.drainNote)
                Spacer()
                if thresholds.drain {
                    Stepper(
                        HatsCopy.getDrainWaitTitle(minutes: thresholds.drainMinutes),
                        value: Binding(
                            get: { thresholds.drainMinutes },
                            set: { minutes in change { $0.setDrainMinutes(minutes) } }
                        ),
                        in: ContextThresholds.drainMinutesRange,
                        step: 1
                    )
                    .font(.system(size: 13))
                    .disabled(!canDrain)
                }
            }
            SettingsNote(text: HatsCopy.drainShort)
        }
    }

    private var afterAnchoring: some View {
        HStack {
            Text(HatsCopy.afterAnchoring).accessibilityHidden(true)
            Spacer()
            Picker(HatsCopy.afterAnchoring, selection: Binding(
                get: { thresholds.afterSave },
                set: { action in change { $0.afterSave = action } }
            )) {
                ForEach(AfterSave.allCases, id: \.self) { action in
                    Text(HatsCopy.getAfterSaveTitle(action)).tag(action)
                }
            }
            .pickerStyle(.menu)
            .labelsHidden()
            .fixedSize()
        }
        .font(.system(size: 13))
        .disabled(thresholds.savePercent == nil)
    }
}
