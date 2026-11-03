import Foundation

/// 5 · Residui di app — `probablyUnused`.
///
/// In M1 copre ciò che controlla lo script: LaunchAgents/LaunchDaemons orfani e Container di app non trovate da Spotlight.
/// `BundleIndex`, Group Containers, Preferences e gli altri controlli del §4.5 arrivano in M4.
public struct LeftoversCategory: CleanupCategory {
    public let id = "leftovers"
    public let title = "Residui di app"
    public static let minimumBytes: Int64 = 1024 * 1024

    public init() {}

    public static var launchDirs: [URL] {
        [Paths.inHome("Library/LaunchAgents"), URL(fileURLWithPath: "/Library/LaunchAgents"), URL(fileURLWithPath: "/Library/LaunchDaemons")]
    }
    public static var containers: URL { Paths.inHome("Library/Containers") }

    public var allowedRoots: [URL] { Self.launchDirs + [Self.containers] }

    public struct OrphanService: Sendable {
        public let plist: URL
        public let missingProgram: String
    }

    /// Se `Program` o `ProgramArguments[0]` è un percorso assoluto che non esiste, è un orfano.
    public static func orphanServices(in dirs: [URL] = launchDirs) -> [OrphanService] {
        var out: [OrphanService] = []
        for dir in dirs {
            let names = (try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? []
            for name in names.sorted() where name.hasSuffix(".plist") {
                let url = dir.appendingPathComponent(name)
                guard FileStat.lstat(url.path) != nil, !isDirectory(url.path), let plist = Plist.read(url) else { continue }
                let program = plist["Program"] as? String ?? (plist["ProgramArguments"] as? [Any])?.first as? String
                if let program, program.hasPrefix("/"), !exists(program) {
                    out.append(OrphanService(plist: url, missingProgram: program))
                }
            }
        }
        return out
    }

    /// Container il cui bundle ID (né il suo prefisso senza l'ultimo componente) non risulta a Spotlight.
    /// `nil` se la cartella non è leggibile.
    public static func orphanContainers(in root: URL = containers) -> [(id: String, url: URL)]? {
        guard let dirs = subdirectories(of: root) else { return nil }
        return dirs.compactMap { d in
            let id = d.lastPathComponent
            if id.hasPrefix("com.apple.") || id.wholeMatch(of: /[0-9A-Fa-f-]{36}/) != nil { return nil }
            if Spotlight.hasBundle(id) { return nil }
            let base = (id as NSString).deletingPathExtension   // com.azienda.app.widget → com.azienda.app
            if Spotlight.hasBundle(base) { return nil }
            return (id, d)
        }
    }

    public func scan(settings: ScanSettings) async throws -> CategoryResult {
        var notes: [String] = []

        let services = Self.orphanServices().map { s in
            CleanupItem(categoryID: id, title: s.plist.lastPathComponent, url: s.plist,
                        kind: s.plist.deletingLastPathComponent().lastPathComponent,
                        sizeBytes: FileStat.lstat(s.plist.path).map { $0.blocks * 512 } ?? 0,
                        safety: .probablyUnused, confidence: .sure,
                        action: .unloadAndTrash(plist: s.plist),
                        requiresAdmin: s.plist.path.hasPrefix("/Library/"),
                        note: "manca \(s.missingProgram)")
        }

        var containerItems: [CleanupItem] = []
        if let orphans = Self.orphanContainers() {
            let sizes = await SizeCalculator.allocatedBytes(orphans.map(\.url))
            for (c, size) in zip(orphans, sizes) {
                guard let size, size >= Self.minimumBytes else { continue }
                containerItems.append(CleanupItem(categoryID: id, title: c.id, url: c.url, kind: "Container",
                                                  sizeBytes: size, safety: .probablyUnused, confidence: .sure,
                                                  action: .moveToTrash, note: "nessuna app con questo ID"))
            }
        } else {
            notes.append("Container non leggibili: serve l'Accesso completo al disco.")
        }
        containerItems.sort { $0.sizeBytes > $1.sizeBytes }

        var parts: [String] = []
        if !services.isEmpty { parts.append("\(services.count) serviz\(services.count == 1 ? "io orfano" : "i orfani")") }
        if !containerItems.isEmpty { parts.append("\(containerItems.count) container") }
        return CategoryResult(
            id: id, title: title,
            summary: parts.isEmpty ? "Nessun residuo trovato" : parts.joined(separator: ", "),
            groups: [
                ItemGroup(id: "services", title: "LaunchAgents e LaunchDaemons orfani", items: services),
                ItemGroup(id: "containers", title: "Container di app che sembrano non esistere più", items: containerItems),
            ],
            notes: notes, threshold: nil)
    }
}
