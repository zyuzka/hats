import SwiftUI

struct CodexAllowedPairsList: View {
    @ObservedObject var model: HatsModel

    private var snapshot: HatsSnapshot { model.snapshot }
    private var pairs: [CodexAllowedPair] { snapshot.settings.codexAllowedPairs.pairs }

    var body: some View {
        if !pairs.isEmpty {
            VStack(alignment: .leading, spacing: 4) {
                Text(HatsCopy.codexPairsTitle).font(.system(size: 11)).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                ForEach(pairs.indices, id: \.self) { index in
                    HStack {
                        Text(snapshot.getTitle(of: pairs[index])).font(.system(size: 12))
                        Spacer()
                        Button(HatsCopy.codexPairRemove) { model.actions?.removeCodexPair(pairs[index]) }
                            .controlSize(.small)
                    }
                }
            }
        }
        if let reason = snapshot.settingsNotSaved {
            Text(HatsCopy.getCodexPairsNotSaved(reason)).font(.system(size: 11)).foregroundStyle(Color.orange)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

extension HatsSnapshot {
    func getTitle(of pair: CodexAllowedPair) -> String {
        let titles = [pair.one, pair.other].map { member in
            codexRows.first { $0.id == member.hat }?.title ?? HatsCopy.codexHatThatIsGone
        }

        return titles.joined(separator: " ↔ ")
    }
}
