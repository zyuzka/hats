import SwiftUI

struct GatewayPanel: View {
    @ObservedObject var model: HatsModel
    @ObservedObject var drafts: SettingsDrafts

    private var snapshot: HatsSnapshot { model.snapshot }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            runRow
            KeepSessionsRow(model: model)
        }
        .padding(.vertical, 8)
    }

    private var runRow: some View {
        VStack(alignment: .leading, spacing: 2) {
            SettingsSwitch(title: "Run the gateway", isOn: Binding(
                get: { snapshot.settings.isGatewayEnabled },
                set: { model.actions?.setGateway(enabled: $0) }
            ))
            SettingsNote(text: runDetail, isAWarning: !snapshot.gateway.isServing)
        }
        .padding(.horizontal, 14)
    }

    private var runDetail: String {
        HatsCopy.gatewayRunDetail(snapshot.gateway, settleSeconds: snapshot.settings.gatewaySettleSeconds)
    }
}
