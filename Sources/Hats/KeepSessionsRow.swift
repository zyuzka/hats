import SwiftUI

struct KeepSessionsRow: View {
    @ObservedObject var model: HatsModel

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            SettingsSwitch(title: HatsCopy.keepSessionsLabel, info: HatsCopy.keepSessionsDetail, isOn: Binding(
                get: { model.snapshot.settings.keepsSessionsOnAccountChange },
                set: { model.actions?.setKeepsSessionsOnAccountChange($0) }
            ))
            SettingsNote(text: HatsCopy.keepSessionsShort)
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
