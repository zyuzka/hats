import SwiftUI

struct CodexGatewayPanel: View {
    @ObservedObject var model: HatsModel

    private var snapshot: HatsSnapshot { model.snapshot }
    private var face: CodexGatewayFace { snapshot.codexGateway }
    private var isOn: Bool {
        CodexGatewayWanted.isWanted(hasCodexHats: face.hasCodexHats, enabled: snapshot.settings.isCodexGatewayEnabled)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                SettingsSwitch(
                    title: "Run the Codex gateway",
                    info: HatsCopy.codexGatewayLimits,
                    isEnabled: face.hasCodexHats,
                    isOn: Binding(
                        get: { isOn },
                        set: { model.actions?.setCodexGateway(enabled: $0) }
                    )
                )
                Text(HatsCopy.codexGatewayRunDetail(face.status, hasCodexHats: face.hasCodexHats))
                    .font(.system(size: 11))
                    .foregroundStyle(isAProblem ? Color.warning : .secondary)
            }
            if let note = face.configNote {
                Text(note).font(.system(size: 11)).foregroundStyle(Color.warning)
            }
            if let account = face.staleServiceAccount {
                Text(HatsCopy.getCodexServiceNote(account, isGatewayServing: face.status.isServing))
                    .font(.system(size: 11))
                    .foregroundStyle(Color.warning)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if face.status.isServing {
                Text(HatsCopy.codexThreadsLine(face.threads)).font(.system(size: 11)).foregroundStyle(.secondary)
            }
            CodexAllowedPairsList(model: model)
        }
        .padding(.vertical, 8)
        .padding(.horizontal, 14)
    }

    private var isAProblem: Bool {
        if case .failed = face.status { return true }
        return face.configNote != nil
    }
}
