import Darwin
import Foundation

/// Trova le cartelle ricreabili dei progetti con la stessa logica del `find … -prune` dello script:
/// quando incontra un target smette di scendere, e salta cartelle nascoste, `*.app` e librerie multimediali.
public enum ProjectScanner {
    public static let targetNames: Set<String> = ["node_modules", "Pods", "build", ".expo", ".next"]
    static let skippedExtensions: Set<String> = ["app", "photoslibrary", "musiclibrary", "fcpbundle"]

    public struct Found: Sendable, Equatable {
        public let url: URL          // la cartella target (es. …/node_modules)
        public let project: URL      // la cartella del progetto
        public let kind: String      // "node_modules", "ios/Pods", "android/build"…
        public let lastActivity: Date
        /// Il lockfile che fissa le versioni da reinstallare (package-lock.json, Podfile.lock…), se c'è.
        public let lockfile: URL?
    }

    static let nodeLockfiles = ["package-lock.json", "yarn.lock", "pnpm-lock.yaml", "bun.lock", "bun.lockb"]

    /// Cerca il lockfile nel progetto e nelle cartelle sopra (monorepo), fino a `stopAt` esclusa.
    static func lockfile(for kind: String, project: URL, stopAt: URL?) -> URL? {
        switch kind {
        case "ios/Pods":
            let url = project.appendingPathComponent("ios/Podfile.lock")
            return exists(url.path) ? url : nil
        case "ios/build", "android/build":
            return nil   // output di compilazione: si ricrea con la build, non serve un lockfile
        default:
            var dir = project
            while dir.path != "/" && dir.path != stopAt?.path {
                for name in nodeLockfiles where exists(dir.appendingPathComponent(name).path) {
                    return dir.appendingPathComponent(name)
                }
                dir = dir.deletingLastPathComponent()
            }
            return nil
        }
    }

    /// Tutte le cartelle target sotto `root`, comprese quelle che poi verranno scartate (`Pods` o `build` fuori posto),
    /// perché anche quelle fermano la discesa come nello script.
    public static func targets(under root: URL, excluded: [URL] = []) -> [URL] {
        let home = Paths.home.path
        let prunedPaths = Set([home + "/Library", home + "/.Trash"] + excluded.map(\.path))
        var out: [URL] = []

        let cPath = strdup(root.path)
        defer { free(cPath) }
        var argv: [UnsafeMutablePointer<CChar>?] = [cPath, nil]
        guard let fts = fts_open(&argv, FTS_PHYSICAL | FTS_NOCHDIR, nil) else { return [] }
        defer { fts_close(fts) }

        while let entry = fts_read(fts) {
            guard Int32(entry.pointee.fts_info) == FTS_D else { continue }
            let path = String(cString: entry.pointee.fts_path)
            let name = (path as NSString).lastPathComponent
            if targetNames.contains(name) {
                out.append(URL(fileURLWithPath: path, isDirectory: true))
                fts_set(fts, entry, FTS_SKIP)
            } else if prunedPaths.contains(path) || name.hasPrefix(".")
                        || skippedExtensions.contains((name as NSString).pathExtension) {
                fts_set(fts, entry, FTS_SKIP)
            }
        }
        return out
    }

    /// Applica le regole sul nome della cartella padre e calcola l'età del progetto.
    public static func classify(_ target: URL, root: URL? = nil) -> Found? {
        let name = target.lastPathComponent
        let parent = target.deletingLastPathComponent()
        let parentName = parent.lastPathComponent
        let project: URL
        let kind: String
        switch name {
        case "node_modules", ".expo", ".next":
            project = parent; kind = name
        case "Pods" where parentName == "ios":
            project = parent.deletingLastPathComponent(); kind = "ios/Pods"
        case "build" where parentName == "ios" || parentName == "android":
            project = parent.deletingLastPathComponent(); kind = "\(parentName)/build"
        default:
            return nil
        }
        // Ultima attività: la data più recente tra cartella, package.json, git, Podfile.lock.
        let candidates = [project.path, project.path + "/package.json", project.path + "/.git/index",
                          project.path + "/ios/Podfile.lock", parent.path + "/Podfile.lock"]
        let mtime = candidates.compactMap { exists($0) ? FileStat.lstat($0)?.mtime : nil }.max() ?? 0
        return Found(url: target, project: project, kind: kind,
                     lastActivity: Date(timeIntervalSince1970: TimeInterval(mtime)),
                     lockfile: lockfile(for: kind, project: project, stopAt: root?.deletingLastPathComponent()))
    }

    public static func scan(root: URL, excluded: [URL] = []) -> [Found] {
        targets(under: root, excluded: excluded).compactMap { classify($0, root: root) }
    }
}
