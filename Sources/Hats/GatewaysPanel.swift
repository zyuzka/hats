import SwiftUI

struct GatewaysPanel: View {
    @ObservedObject var model: HatsModel
    @ObservedObject var drafts: SettingsDrafts

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                title(Tool.claudeCode)
                GatewayPanel(model: model, drafts: drafts)
                Divider().padding(.horizontal, 14).padding(.vertical, 6)
                title(Tool.codex)
                CodexGatewayPanel(model: model)
                Divider().padding(.horizontal, 14).padding(.vertical, 6)
                SettingsAdvanced(
                    summary: HatsCopy.gatewayAdvanced,
                    needsAttention: GatewayAdvancedRows.needsAttention(model.snapshot, drafts: drafts)
                ) {
                    GatewayAdvancedRows(model: model, drafts: drafts).padding(.horizontal, -14)
                    CodexPortRow(model: model, drafts: drafts).padding(.horizontal, -14)
                }
                .padding(.horizontal, 14)
            }
            .padding(.vertical, 8)
        }
    }

    private func title(_ tool: Tool) -> some View {
        SettingsHeading(title: tool.displayName)
            .padding(.horizontal, 14).padding(.top, 2)
    }
}
