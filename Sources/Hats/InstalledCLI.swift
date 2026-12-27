import Foundation

struct InstalledCLI: Equatable {
    let file: String
    var links: [String]

    static func group(_ links: [String]) -> [InstalledCLI] {
        var found: [InstalledCLI] = []
        for link in links {
            let file = URL(fileURLWithPath: link).resolvingSymlinksInPath().path
            guard let index = found.firstIndex(where: { $0.file == file }) else {
                found.append(InstalledCLI(file: file, links: [link]))
                continue
            }
            if !found[index].links.contains(link) { found[index].links.append(link) }
        }

        return found
    }

    func findUntried(after tried: [SkippedCopy]) -> InstalledCLI? {
        let own = tried.filter { links.contains($0.path) }
        guard own.allSatisfy(\.couldNotStart) else { return nil }
        guard let last = links.lastIndex(where: { link in own.contains { $0.path == link } }) else { return self }
        let rest = Array(links[(last + 1)...])

        return rest.isEmpty ? nil : InstalledCLI(file: file, links: rest)
    }
}

extension [InstalledCLI] {
    func getLastOfEachFile(_ copies: [SkippedCopy]) -> [SkippedCopy] {
        copies.enumerated().filter { index, copy in
            let links = first { $0.links.contains(copy.path) }?.links ?? [copy.path]
            return !copies[(index + 1)...].contains { links.contains($0.path) }
        }
        .map(\.element)
    }
}
