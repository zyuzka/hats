import Foundation

struct InstalledCLI: Equatable {
    let file: String
    var links: [String]

    static func createList(of links: [String], isSameFile: PathPairTest) -> [InstalledCLI] {
        var found: [InstalledCLI] = []
        for link in links {
            if let index = found.firstIndex(where: { $0.links.contains(link) || isSameFile($0.links[0], link) }) {
                if !found[index].links.contains(link) { found[index].links.append(link) }
                continue
            }
            found.append(InstalledCLI(
                file: URL(fileURLWithPath: link).resolvingSymlinksInPath().path,
                links: [
                    link,
                ]
            ))
        }

        return found
    }

    func findUntried(after tried: [SkippedCopy]) -> InstalledCLI? {
        let own = tried.filter { links.contains($0.path) }
        guard own.allSatisfy(\.couldNotStart) else { return nil }
        let paths = own.flatMap(\.triedPaths)
        guard let last = links.lastIndex(where: paths.contains) else { return self }
        let rest = Array(links[(last + 1)...])

        return rest.isEmpty ? nil : InstalledCLI(file: file, links: rest)
    }
}
