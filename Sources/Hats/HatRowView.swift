import SwiftUI

struct HatRowView: View {
    let row: HatRowState
    let isChanging: Bool
    let handover: String?
    let display: UsageDisplay
    let tool: Tool
    let onWear: () -> Void
    let onRelogin: () -> Void

    @State private var hovering = false
    @State private var showsBlocker = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button(action: tapped) { main.contentShape(Rectangle()) }
                .buttonStyle(.plain)
                .focusable(KeyboardNavigation.isOn && row.click != .nothing)
                .accessibilityHint(hint)
            if showsBlocker, let blocker = row.blocker { blockerRow(blocker) }
        }
        .background(
            RoundedRectangle(cornerRadius: 6)
                .fill(lit ? Color.accentColor : Color.clear)
        )
        .padding(.horizontal, 6)
        .onHover { hovering = $0 }
    }

    private var hint: String {
        switch row.click {
        case .nothing: return ""
        case .wear: return "Puts on this hat"
        case .showBlocker: return "Shows why this hat cannot be put on"
        }
    }

    private var lit: Bool { hovering && row.click == .wear }

    private var main: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            wornMark
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 6) {
                    Text(row.title).font(.system(size: 13, weight: row.isWearing ? .semibold : .regular))
                        .lineLimit(1).truncationMode(.middle).layoutPriority(1)
                        .foregroundColor(row.isOnVacation && !lit ? Color(nsColor: ProviderColors.vacation) : nil)
                    if row.title != row.address {
                        Text(row.address).font(.system(size: 11)).foregroundStyle(secondary)
                            .lineLimit(1).truncationMode(.middle).help(row.address)
                    }
                    Spacer(minLength: 2)
                    trailing.fixedSize().layoutPriority(2)
                }
                if row.isOnVacation {
                    Text(HatsCopy.vacationMark).font(.system(size: 11)).foregroundStyle(secondary)
                }
                detail
            }
        }
        .foregroundStyle(lit ? Color.white : Color.primary)
        .padding(.vertical, 6).padding(.horizontal, 8)
    }

    private var secondary: Color { lit ? Color.white.opacity(0.85) : .secondary }

    @ViewBuilder private var wornMark: some View {
        switch RowMark.of(row, tool: tool) {
        case .hat(let tool):
            HatMarkView(tool: tool)
        case .blank:
            Color.clear.frame(width: HatMark.rowWidth, height: 1)
        }
    }

    private var detail: some View {
        let lines = RowDetail.lines(of: row, display: display, handover: handover)
        return ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
            switch line {
            case .text(let text, let spoken):
                Text(text).font(.system(size: 11)).foregroundStyle(secondary)
                    .accessibilityLabel(spoken ?? text)
            case .bar(let bar):
                UsageBarView(bar: bar, secondary: secondary, lit: lit)
            }
        }
    }

    @ViewBuilder private var trailing: some View {
        if isChanging {
            Text("changing…").font(.system(size: 11)).foregroundStyle(secondary)
        } else if row.isWearing {
            Text("On now").font(.system(size: 11)).foregroundStyle(secondary)
        } else if let blocker = row.blocker {
            Text(blocker).font(.system(size: 11)).foregroundStyle(Color.warning)
        } else if lit {
            Text("click to wear").font(.system(size: 11)).foregroundStyle(secondary)
        } else if let expiry = row.expiry {
            Text(expiry).font(.system(size: 11)).foregroundStyle(Color.warning)
        }
    }

    private func blockerRow(_ blocker: String) -> some View {
        HStack {
            Text(HatsCopy.cannotWear(blocker)).font(.system(size: 11)).foregroundStyle(.secondary)
            Spacer()
            Button(row.loginAction, action: onRelogin).controlSize(.small)
        }
        .padding(.leading, 30).padding(.trailing, 8).padding(.bottom, 6)
    }

    private func tapped() {
        guard !isChanging else { return }
        switch row.click {
        case .nothing: return
        case .wear: onWear()
        case .showBlocker: showsBlocker.toggle()
        }
    }
}
