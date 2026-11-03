import Foundation

/// 4 · Residui di app — `probablyUnused`.
///
/// Confronta i file in Libreria con le app installate (`BundleIndex`, §4.4). Le funzioni `orphanServices` e
/// `orphanContainers` restano anche nella versione dello script (Spotlight), per il confronto in `lustro-report`.
public struct LeftoversCategory: CleanupCategory {
    public let id = "leftovers"
    public let title = "Residui di app"
    public static let minimumBytes: Int64 = 1024 * 1024

    public init() {}

    public static var launchDirs: [URL] {
        [Paths.inHome("Library/LaunchAgents"), URL(fileURLWithPath: "/Library/LaunchAgents"), URL(fileURLWithPath: "/Library/LaunchDaemons")]
    }
    public static var containers: URL { Paths.inHome("Library/Containers") }

    public var allowedRoots: [URL] { Self.launchDirs + Self.libraryFolders.map(\.url) }

    /// Le cartelle della Libreria da confrontare con le app installate.
    public static var libraryFolders: [(id: String, title: String, url: URL)] {
        [("containers", "Container", Paths.inHome("Library/Containers")),
         ("groupContainers", "Group Containers", Paths.inHome("Library/Group Containers")),
         ("preferences", "Preferenze", Paths.inHome("Library/Preferences")),
         ("savedState", "Stato salvato delle finestre", Paths.inHome("Library/Saved Application State")),
         ("httpStorages", "Dati di rete", Paths.inHome("Library/HTTPStorages")),
         ("webkit", "Dati web", Paths.inHome("Library/WebKit")),
         ("caches", "Cache", Paths.inHome("Library/Caches")),
         ("appSupport", "Application Support", Paths.inHome("Library/Application Support"))]
    }

    /// Qualcosa toccato da meno di così probabilmente è ancora usato: non si propone (vale per tutto tranne i servizi).
    public static let recentDays = 30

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

    /// Ciò che gestiscono già altre categorie (cache dei package manager, regole delle app): qui non si ripete.
    static var ownedElsewhere: Set<String> {
        let tools = PackageManagersCategory.tools.flatMap(\.paths).map(\.path)
        let rules = AppCacheRules.all.flatMap { rule -> [String] in
            let (clean, protected) = rule.resolve(nil)
            return (clean + protected).map(\.url.path)
        }
        return Set(tools + rules)
    }

    /// Nomi in stile bundle ID (`com.azienda.app`): almeno tre parti.
    static func looksLikeBundleID(_ name: String) -> Bool {
        name.wholeMatch(of: /[A-Za-z0-9-]+\.[A-Za-z0-9-]+\.[A-Za-z0-9.\-_ ]+/) != nil
    }

    static func isApple(_ name: String) -> Bool {
        let lower = name.lowercased()
        return lower.hasPrefix("com.apple.") || lower.hasPrefix("group.com.apple.") || lower.contains(".com.apple.")
            || lower.hasPrefix("apple") || appleNames.contains(lower)
    }

    /// Cartelle di Application Support create da macOS con un nome semplice.
    static let appleNames: Set<String> = [
        "addressbook", "callhistorydb", "callhistorytransactions", "clouddocs", "crashreporter", "diskimages",
        "dock", "facetime", "fileprovider", "icdd", "icloud", "knowledge", "mobilesync", "networkserviceproxy",
        "quick look", "syncservices", "animoji", "accounts", "familycircle", "identityservicesd", "caches",
        "com.apple.sharedfilelist", "homeenergyd", "locationaccessstored", "videoconference", "ubiquity",
    ]

    /// Ultima modifica: la cartella stessa e ciò che ha dentro al primo livello.
    /// Ultima modifica: la più recente tra la cartella e ciò che contiene, fino a cinque livelli (al massimo 3000 elementi):
    /// nei Container i dati stanno in `Data/Library/…`.
    /// Un'app che gira aggiorna i suoi file: è il miglior indizio di quando è stata usata l'ultima volta.
    public static func lastModified(_ url: URL) -> Date? {
        var latest = FileStat.lstat(url.path)?.modificationDate
        guard let walker = FileManager.default.enumerator(at: url, includingPropertiesForKeys: nil) else { return latest }
        var seen = 0
        for case let child as URL in walker {
            seen += 1
            if seen > 3000 { break }
            if walker.level >= 5 { walker.skipDescendants() }
            if let d = FileStat.lstat(child.path)?.modificationDate, d > (latest ?? .distantPast) { latest = d }
        }
        return latest
    }

    public func scan(settings: ScanSettings) async throws -> CategoryResult {
        let now = Date()
        var notes: [String] = []
        let kept = Set(settings.keptPaths)
        let policy = PathPolicy(excluded: settings.excludedPaths)
        let index = await Task.detached { BundleIndex.build() }.value
        let owned = Self.ownedElsewhere

        let services = Self.orphanServices().filter { !kept.contains($0.plist.path) }.map { s in
            CleanupItem(categoryID: id, title: s.plist.lastPathComponent, url: s.plist,
                        kind: s.plist.deletingLastPathComponent().lastPathComponent,
                        sizeBytes: FileStat.lstat(s.plist.path).map { $0.blocks * 512 } ?? 0,
                        lastActivity: FileStat.lstat(s.plist.path)?.modificationDate,
                        safety: .probablyUnused, confidence: .sure,
                        action: .unloadAndTrash(plist: s.plist),
                        requiresAdmin: s.plist.path.hasPrefix("/Library/"),
                        note: "manca \(s.missingProgram)")
        }
        var groups = [ItemGroup(id: "services", title: "LaunchAgents e LaunchDaemons orfani", items: services)]

        for folder in Self.libraryFolders {
            guard let names = try? FileManager.default.contentsOfDirectory(atPath: folder.url.path) else {
                if FileManager.default.fileExists(atPath: folder.url.path) { notes.append("\(folder.title) non leggibili: serve l'Accesso completo al disco.") }
                continue
            }
            // Candidati: nome, URL, se il confronto è sicuro.
            var candidates: [(name: String, url: URL, confidence: Confidence)] = []
            for name in names.sorted() where !name.hasPrefix(".") {
                let url = folder.url.appendingPathComponent(name)
                if kept.contains(url.path) || owned.contains(url.path) || policy.isExcluded(url) || Self.isApple(name) { continue }
                switch folder.id {
                case "containers":
                    if name.wholeMatch(of: /[0-9A-Fa-f-]{36}/) != nil || index.knows(bundleID: name) { continue }
                    candidates.append((name, url, index.knowsVendor(of: name) ? .uncertain : .sure))
                case "groupContainers":
                    if index.knows(groupContainer: name) { continue }
                    candidates.append((name, url, .uncertain))
                case "preferences":
                    guard name.hasSuffix(".plist") else { continue }
                    let bid = String(name.dropLast(6))
                    guard Self.looksLikeBundleID(bid), !index.knows(bundleID: bid), !index.knowsVendor(of: bid) else { continue }
                    candidates.append((bid, url, .uncertain))
                case "savedState":
                    guard name.hasSuffix(".savedState") else { continue }
                    let bid = String(name.dropLast(11))
                    guard !index.knows(bundleID: bid), !index.knowsVendor(of: bid) else { continue }
                    candidates.append((bid, url, .uncertain))
                case "appSupport":
                    if Self.looksLikeBundleID(name) ? index.knows(bundleID: name) || index.knowsVendor(of: name) : index.knows(name: name) { continue }
                    candidates.append((name, url, .uncertain))
                default:   // httpStorages, webkit, caches: per bundle ID
                    let bid = name.hasSuffix(".binarycookies") ? String(name.dropLast(14)) : name
                    // Fuori dai Container basta un'app dello stesso sviluppatore per non proporla: potrebbe essere un suo componente.
                    guard Self.looksLikeBundleID(bid), !index.knows(bundleID: bid), !index.knowsVendor(of: bid) else { continue }
                    candidates.append((bid, url, .uncertain))
                }
            }
            // Ancora usato di recente: non si propone.
            candidates = candidates.filter { c in
                Self.lastModified(c.url).map { now.timeIntervalSince($0) > TimeInterval(Self.recentDays * 86400) } ?? true
            }
            let sizes = await SizeCalculator.allocatedBytes(candidates.map(\.url))
            let items = zip(candidates, sizes).compactMap { c, size -> CleanupItem? in
                guard let size, size >= Self.minimumBytes else { return nil }
                return CleanupItem(categoryID: id, title: c.name, url: c.url, kind: folder.title, sizeBytes: size,
                                   lastActivity: Self.lastModified(c.url), safety: .probablyUnused, confidence: c.confidence,
                                   action: .moveToTrash,
                                   note: c.confidence == .sure ? "nessuna app installata con questo ID"
                                       : folder.id == "appSupport" ? "nessuna app con questo nome: verifica prima"
                                       : "nessuna app con questo ID, ma potrebbe appartenere a un'app rinominata o a un componente")
            }.sorted { $0.sizeBytes > $1.sizeBytes }
            if !items.isEmpty { groups.append(ItemGroup(id: folder.id, title: folder.title, items: items)) }
        }

        let total = groups.flatMap(\.items).count
        var parts: [String] = []
        if !services.isEmpty { parts.append("\(services.count) serviz\(services.count == 1 ? "io orfano" : "i orfani")") }
        let others = total - services.count
        if others > 0 { parts.append("\(others) cartell\(others == 1 ? "a" : "e") di app non installate") }
        if !kept.isEmpty { notes.append("\(kept.count) voci tenute non vengono più proposte (Impostazioni).") }
        return CategoryResult(id: id, title: title,
                              summary: parts.isEmpty ? "Nessun residuo trovato" : parts.joined(separator: ", "),
                              groups: groups, notes: notes, threshold: nil)
    }
}
