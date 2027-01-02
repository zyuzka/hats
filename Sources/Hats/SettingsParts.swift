import SwiftUI

struct SettingsNote: View {
    let text: String
    var isAWarning = false

    var body: some View {
        Text(text)
            .font(.system(size: 11))
            .foregroundStyle(isAWarning ? Color.warning : .secondary)
            .fixedSize(horizontal: false, vertical: true)
    }
}

struct SettingsInfo: View {
    let about: String
    let text: String
    @State private var isOpen = false

    var body: some View {
        Button { isOpen.toggle() } label: {
            Image(systemName: "info.circle").font(.system(size: 12)).foregroundStyle(.secondary)
        }
        .buttonStyle(.plain)
        .help("More about this")
        .accessibilityLabel("More about: \(about)")
        .popover(isPresented: $isOpen, arrowEdge: .bottom) {
            Text(text)
                .font(.system(size: 12))
                .fixedSize(horizontal: false, vertical: true)
                .frame(width: 300, alignment: .leading)
                .padding(14)
        }
    }
}

struct SettingsHeading: View {
    let title: String
    var info: String?

    var body: some View {
        HStack(spacing: 5) {
            Text(title).font(.system(size: 13, weight: .semibold)).accessibilityAddTraits(.isHeader)
            if let info { SettingsInfo(about: title, text: info) }
        }
    }
}

struct SettingsSwitch: View {
    let title: String
    var info: String?
    var isEnabled = true
    let isOn: Binding<Bool>

    var body: some View {
        HStack(spacing: 5) {
            Text(title).font(.system(size: 13)).accessibilityHidden(true)
            if let info { SettingsInfo(about: title, text: info) }
            Spacer()
            Toggle(title, isOn: isOn).toggleStyle(.switch).labelsHidden().disabled(!isEnabled)
        }
    }
}

struct SettingsAdvanced<Content: View>: View {
    let summary: String
    let needsAttention: Bool
    @ViewBuilder let content: () -> Content
    @State private var isOpened = false

    private var isOpen: Bool { isOpened || needsAttention }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Button { isOpened = !isOpen } label: {
                HStack(spacing: 6) {
                    Image(systemName: isOpen ? "chevron.down" : "chevron.right")
                        .font(.system(size: 10, weight: .semibold)).foregroundStyle(.secondary).frame(width: 10)
                    Text("Advanced").font(.system(size: 13))
                    Text(summary).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
                    Spacer()
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(needsAttention)
            .accessibilityValue(isOpen ? "expanded" : "collapsed")
            if isOpen { content() }
        }
    }
}
