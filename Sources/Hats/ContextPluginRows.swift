import SwiftUI

struct ContextPluginRows: View {
    @ObservedObject var model: HatsModel

    private var snapshot: HatsSnapshot { model.snapshot }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            SessionHandoffRowView(
                row: snapshot.sessionHandoff,
                install: { model.actions?.installSessionHandoff() },
                update: { model.actions?.updateSessionHandoff() },
                remove: { model.actions?.removeSessionHandoff() }
            )
            Divider()
            CodexPluginRowView(
                row: snapshot.codexPlugin,
                install: { model.actions?.installCodexPlugin() },
                update: { model.actions?.updateCodexPlugin() },
                refresh: { model.actions?.refreshCodexPlugin() },
                remove: { model.actions?.removeCodexPlugin() }
            )
            Divider()
        }
    }
}
