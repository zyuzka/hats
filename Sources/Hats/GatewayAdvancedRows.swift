import SwiftUI

struct GatewayAdvancedRows: View {
    @ObservedObject var model: HatsModel
    @ObservedObject var drafts: SettingsDrafts

    private var snapshot: HatsSnapshot { model.snapshot }

    static func needsAttention(_ snapshot: HatsSnapshot, drafts: SettingsDrafts) -> Bool {
        let hasABadNumber = [SettingsField.port, .settle, .codexPort].contains {
            drafts.getState($0, in: snapshot.settings).reason != nil
        }
        if hasABadNumber || snapshot.portRefusal != nil || snapshot.gatewayCheckTrouble != nil { return true }
        if case .failed = snapshot.gateway { return true }

        guard let report = snapshot.environment, report.verdict != .withdrawn else { return false }

        return isAWarning(report, in: snapshot)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            portRow
            GatewaySettleRow(model: model, drafts: drafts)
            profileRow
            HStack(spacing: 8) {
                if snapshot.settings.isGatewayEnabled {
                    Button("Restart gateway") { model.actions?.restartGateway() }
                }
                Button("Copy variables") { model.actions?.copyVariables() }
            }
            .controlSize(.small).padding(.horizontal, 14)
        }
    }

    private var portRow: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 8) {
                Text(HatsCopy.gatewayPortLabel).font(.system(size: 13))
                DigitField(
                    text: portState.text,
                    placeholder: "8787",
                    label: HatsCopy.gatewayPortLabel,
                    change: { drafts.setText($0, of: .port, in: snapshot.settings) },
                    submit: { drafts.apply(.port, model) },
                    cancel: { drafts.reset(.port) }
                )
                .frame(width: 70)
                if isAPortWorthWalkingPast, AppSettings.isAUsablePort(nextPortToTry) {
                    Button(String("Try \(nextPortToTry)")) { walkToTheNextPort() }
                }
            }
            .controlSize(.small)
            if let reason = portState.reason {
                Text(reason).font(.system(size: 11)).foregroundStyle(Color.warning)
            }
            if let refusal = snapshot.portRefusal {
                Text("the port did not change: \(refusal)").font(.system(size: 11))
                    .foregroundStyle(Color.warning)
            }
            if let retired = snapshot.retiredPort {
                Text(HatsCopy.retiredListener(
                    port: retired,
                    dependants: snapshot.sessionsThrough(port: retired),
                    keptByTheTypedPort: typedPort == retired
                ))
                .font(.system(size: 11)).foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 14)
    }

    private var portState: SettingsFieldState { drafts.getState(.port, in: snapshot.settings) }

    private var typedPort: Int? { TypedNumber.typed(portState.text) }

    private var isAPortWorthWalkingPast: Bool {
        if snapshot.portRefusal != nil { return true }
        if case .failed = snapshot.gateway { return true }
        return false
    }

    private var nextPortToTry: Int { (typedPort ?? snapshot.settings.gatewayPort) + 1 }

    private func walkToTheNextPort() {
        let next = nextPortToTry
        drafts.reset(.port)
        model.actions?.applyGatewayPort(next)
    }

    @ViewBuilder private var profileRow: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Shell profile").font(.system(size: 13))
            if let trouble = snapshot.gatewayCheckTrouble {
                Text(HatsCopy.getGatewayCheckTrouble(trouble)).font(.system(size: 11)).foregroundStyle(Color.warning)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let report = snapshot.environment {
                Text(profileDetail(report)).font(.system(size: 11))
                    .foregroundStyle(Self.isAWarning(report, in: snapshot) ? Color.warning : .secondary)
                if case .foreign = report.verdict, snapshot.settings.foreignProfileResolution == .undecided,
                   snapshot.gateway.isServing {
                    HStack(spacing: 8) {
                        Button("Use the gateway instead") { model.actions?.takeOverProfile() }
                        Button("Keep mine") { model.actions?.keepMyProfile() }
                    }
                    .controlSize(.small)
                }
            }
        }
        .padding(.horizontal, 14)
    }

    private static func isAWarning(_ report: GatewayEnvironmentReport, in snapshot: HatsSnapshot) -> Bool {
        guard report.isWarning else { return false }
        if case .foreign = report.verdict { return snapshot.settings.foreignProfileResolution == .undecided }

        return true
    }

    private func profileDetail(_ report: GatewayEnvironmentReport) -> String {
        if let line = report.menuLine { return line }
        return (report.profilePath ?? "profile")
            + " · shells opened from now on send their sessions through the gateway"
    }
}
