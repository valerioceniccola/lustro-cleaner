import Darwin
import Foundation

/// Svuota il Cestino: l'unica azione definitiva di Lustro, fatta solo su richiesta esplicita e con conferma.
/// Come il Finder svuota tutto: il Cestino della home e quelli dei dischi esterni collegati.
public struct TrashEmptier: Sendable {
    public struct Item: Identifiable, Sendable, Hashable {
        public var id: String { url.path }
        public let url: URL
        public let bytes: Int64
        /// Le app che tengono aperto qualcosa dentro questo elemento.
        public let usedBy: [String]
        public var isInUse: Bool { !usedBy.isEmpty }
    }

    public let trashFolders: [URL]
    public let ops: any FileOperations
    /// Per ogni cartella del Cestino: percorso aperto → nomi delle app. Nei test si sostituisce.
    public let openFiles: @Sendable (URL) -> [String: Set<String>]

    public init(trashFolders: [URL] = TrashEmptier.allTrashFolders(), ops: any FileOperations = SystemFileOperations(),
                openFiles: @escaping @Sendable (URL) -> [String: Set<String>] = TrashEmptier.openFilesWithLsof) {
        self.trashFolders = trashFolders
        self.ops = ops
        self.openFiles = openFiles
    }

    /// `~/.Trash` e `/Volumes/<disco>/.Trashes/<uid>` dei dischi collegati.
    public static func allTrashFolders() -> [URL] {
        var folders = [Paths.inHome(".Trash")]
        let uid = getuid()
        for volume in (try? FileManager.default.contentsOfDirectory(atPath: "/Volumes")) ?? [] {
            let trash = URL(fileURLWithPath: "/Volumes").appendingPathComponent(volume).appendingPathComponent(".Trashes/\(uid)")
            if isDirectory(trash.path) { folders.append(trash) }
        }
        return folders
    }

    /// Chi tiene aperto qualcosa nel Cestino, secondo `lsof`. Se `lsof` non risponde, nessun elemento risulta in uso.
    public static func openFilesWithLsof(_ folder: URL) -> [String: Set<String>] {
        guard let out = Shell.run(URL(fileURLWithPath: "/usr/sbin/lsof"), ["-F", "cn", "+D", folder.path], timeout: 60) else { return [:] }
        var result: [String: Set<String>] = [:]
        var command = ""
        for line in out.stdout.split(separator: "\n") {
            guard let tag = line.first else { continue }
            let value = String(line.dropFirst())
            if tag == "c" { command = value }
            if tag == "n", value.hasPrefix(folder.path) { result[value, default: []].insert(command) }
        }
        return result
    }

    /// Gli elementi al primo livello di ogni Cestino, con peso e app che li usano.
    public func contents() -> [Item] {
        trashFolders.flatMap { folder -> [Item] in
            let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
            let open = openFiles(folder)
            return names.filter { $0 != ".DS_Store" }.sorted().map { name in
                let url = folder.appendingPathComponent(name)
                let users = open.filter { $0.key == url.path || $0.key.hasPrefix(url.path + "/") }.values.reduce(into: Set<String>()) { $0.formUnion($1) }
                return Item(url: url, bytes: SizeCalculator.allocatedBytes(url) ?? 0, usedBy: users.sorted())
            }
        }
    }

    /// Vero solo per elementi direttamente dentro una cartella del Cestino: nient'altro si elimina mai.
    func isInsideTrash(_ url: URL) -> Bool {
        let parent = url.deletingLastPathComponent().standardizedFileURL.path
        return trashFolders.contains { $0.standardizedFileURL.path == parent } && FileStat.lstat(url.path) != nil
    }

    /// Elimina gli elementi. Quelli in uso si saltano, a meno di `forceInUse`; con `forceInUse` si tolgono anche i blocchi.
    /// In modalità prova non elimina nulla e registra cosa farebbe.
    public func empty(_ items: [Item], forceInUse: Bool, dryRun: Bool) -> [LogEntry] {
        items.map { item in
            func entry(_ result: String) -> LogEntry {
                LogEntry(category: "trash", item: item.url.path, action: "emptyTrash", bytes: result == "ok" ? item.bytes : 0,
                         result: result, dryRun: dryRun)
            }
            guard isInsideTrash(item.url) else { return entry("saltata: non è nel Cestino") }
            if item.isInUse && !forceInUse { return entry("saltata: in uso da \(item.usedBy.joined(separator: ", "))") }
            if dryRun { return entry("ok") }
            do {
                try ops.remove(item.url)
                return entry("ok")
            } catch {
                guard forceInUse else { return entry("errore: \(error.localizedDescription)") }
                ops.unlock(item.url)
                do {
                    try ops.remove(item.url)
                    return entry("ok")
                } catch {
                    return entry("errore: \(error.localizedDescription)")
                }
            }
        }
    }
}
