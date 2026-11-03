import Foundation

/// 1 · Progetti dormienti — `regenerable`.
public struct DormantProjectsCategory: CleanupCategory {
    public let id = "dormantProjects"
    public let title = "Progetti dormienti"
    public let roots: [URL]
    public var allowedRoots: [URL] { roots }

    public init(roots: [URL]) { self.roots = roots }

    public static let threshold: Int64 = 5 * GB.one

    public func scan(settings: ScanSettings) async throws -> CategoryResult {
        let now = Date()
        let policy = PathPolicy(excluded: settings.excludedPaths)
        var notes: [String] = []

        var found: [ProjectScanner.Found] = []
        for root in roots {
            guard isDirectory(root.path) else {
                notes.append("Cartella \(Paths.short(root.path)) non trovata.")
                continue
            }
            found += ProjectScanner.scan(root: root, excluded: settings.excludedPaths)
        }
        let dormant = found.filter {
            Int(now.timeIntervalSince($0.lastActivity)) / 86400 >= settings.dormantDays
                && policy.allows($0.url, roots: roots)
        }

        let sizes = await SizeCalculator.allocatedBytes(dormant.map(\.url))
        let items: [CleanupItem] = zip(dormant, sizes).compactMap { f, size in
            guard let size else { return nil }
            let age = Int(now.timeIntervalSince(f.lastActivity)) / 86400
            // Senza lockfile reinstallare potrebbe dare versioni diverse (o non riuscire): mai preselezionato.
            let needsLockfile = f.kind != "ios/build" && f.kind != "android/build"
            let safe = !needsLockfile || f.lockfile != nil
            return CleanupItem(
                categoryID: id,
                title: f.project.lastPathComponent,
                detail: Paths.short(f.url.path),
                url: f.url,
                kind: f.kind,
                sizeBytes: size,
                lastActivity: f.lastActivity,
                safety: .regenerable,
                confidence: safe ? .sure : .uncertain,
                action: .moveToTrash,
                preselected: safe && age >= settings.preselectDays,
                note: safe ? nil : "nessun lockfile: reinstallare potrebbe dare versioni diverse"
            )
        }.sorted { $0.sizeBytes > $1.sizeBytes }

        notes.append("Con pnpm lo spazio reale liberato è minore, perché i file sono collegati allo store. Lo recupera lo step Package manager.")
        let summary = items.isEmpty
            ? "Nessuna cartella ferma da oltre \(settings.dormantDays) giorni"
            : "\(items.count) cartelle ferme da oltre \(settings.dormantDays) giorni"
        return CategoryResult(id: id, title: title, summary: summary,
                              groups: [ItemGroup(id: id, title: title, items: items)],
                              notes: notes, threshold: settings.threshold(id, default: Self.threshold))
    }
}
