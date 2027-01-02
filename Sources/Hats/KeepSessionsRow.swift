import SwiftUI

struct KeepSessionsRow: View {
    @ObservedObject var model: HatsModel

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Toggle(isOn: Binding(
                get: { model.snapshot.settings.keepsSessionsOnAccountChange },
                set: { model.actions?.setKeepsSessionsOnAccountChange($0) }
            )) { Text(HatsCopy.keepSessionsLabel).font(.system(size: 13)) }
            .toggleStyle(.switch)
            Text(HatsCopy.keepSessionsDetail)
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            ForEach(HatsCopy.getKeepSessionsWarnings(model.snapshot), id: \.self) { warning in
                Text(warning)
                    .font(.system(size: 11))
                    .foregroundStyle(Color.warning)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.horizontal, 14)
    }
}
