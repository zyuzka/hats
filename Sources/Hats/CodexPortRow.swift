import SwiftUI

struct CodexPortRow: View {
    @ObservedObject var model: HatsModel
    @ObservedObject var drafts: SettingsDrafts

    private var snapshot: HatsSnapshot { model.snapshot }
    private var portState: SettingsFieldState { drafts.getState(.codexPort, in: snapshot.settings) }

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 8) {
                Text(HatsCopy.codexGatewayPortLabel).font(.system(size: 13))
                DigitField(
                    text: portState.text,
                    placeholder: String(snapshot.settings.codexPort),
                    label: HatsCopy.codexGatewayPortLabel,
                    change: { drafts.setText($0, of: .codexPort, in: snapshot.settings) },
                    submit: { drafts.apply(.codexPort, model) },
                    cancel: { drafts.reset(.codexPort) }
                )
                .frame(width: 70)
            }
            .controlSize(.small)
            if let reason = portState.reason {
                Text(reason).font(.system(size: 11)).foregroundStyle(Color.warning)
            }
        }
        .padding(.horizontal, 14)
    }
}
