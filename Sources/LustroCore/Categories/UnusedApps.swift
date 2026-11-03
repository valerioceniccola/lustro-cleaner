import AppKit
import Foundation

/// 7 · App non usate — solo elenco. Lustro non le disinstalla: lo fa AppCleaner (§2).
public struct UnusedAppsCategory: CleanupCategory {
    public let id = "unusedApps"
    public let title = "App non usate"
    public static let appCleanerBundleID = "net.freemacsoft.AppCleaner"

    public init() {}

    public static var appFolders: [URL] {
        [URL(fileURLWithPath: "/Applications"), Paths.inHome("Applications")]
    }

    public var allowedRoots: [URL] { Self.appFolders }

    /// Le app non si cancellano da qui, e queste non si cancellano proprio.
    static let neverListed: Set<String> = ["com.apple.Safari", appCleanerBundleID]
    /// Web app create con Safari ("Aggiungi al Dock"): i loro dati stanno nel container protetto di Safari,
    /// quindi non c'è modo di sapere quando le usi. Meglio non elencarle che segnalarle a torto.
    static let webAppPrefix = "com.apple.Safari.WebApp"

    public struct App: Sendable {
        public let url: URL
        public let name: String
        public let bundleID: String?
        /// La data più recente tra ultimo uso (Spotlight) e gli indizi d'uso nella Libreria.
        public let lastActivity: Date?
        /// Vero se `lastActivity` viene da Spotlight, falso se solo da indizi.
        public let fromSpotlight: Bool
        public let dateAdded: Date?
        /// Installata dall'App Store: se serve si riscarica gratis.
        public let fromAppStore: Bool
    }

    /// I `.app` in `/Applications` e `~/Applications`, anche dentro le sottocartelle (es. `Utilities`, `MAMP`),
    /// senza entrare nei bundle.
    public static func bundles(in folders: [URL] = appFolders) -> [URL] {
        var out: [URL] = []
        for folder in folders {
            for name in ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []).sorted() where !name.hasPrefix(".") {
                let url = folder.appendingPathComponent(name)
                if url.pathExtension == "app" {
                    out.append(url)
                } else if FileStat.lstat(url.path)?.isDirectory == true {
                    for inner in ((try? FileManager.default.contentsOfDirectory(atPath: url.path)) ?? []).sorted()
                    where inner.hasSuffix(".app") {
                        out.append(url.appendingPathComponent(inner))
                    }
                }
            }
        }
        // Le app di sistema (es. Safari, collegata da /System) non si possono disinstallare.
        return out.filter { !PathPolicy.normalize($0).hasPrefix("/System/") }
    }

    /// Spotlight non registra sempre l'ultimo uso: si guardano anche i file che l'app aggiorna quando gira
    /// (preferenze, stato salvato, cache, container).
    public static func usageClues(bundleID: String, name: String? = nil, library: URL = Paths.inHome("Library")) -> Date? {
        var paths = [
            "Preferences/\(bundleID).plist",
            "Saved Application State/\(bundleID).savedState",
            "Caches/\(bundleID)",
            "HTTPStorages/\(bundleID)",
            "WebKit/\(bundleID)",
            "Application Support/\(bundleID)",
            "Containers/\(bundleID)",
            "Containers/\(bundleID)/Data/Library/Preferences/\(bundleID).plist",
            "Containers/\(bundleID)/Data/Library/Caches",
        ]
        if let name, !name.isEmpty, !name.contains("/") { paths.append("Application Support/\(name)") }
        return paths.compactMap { FileStat.lstat(library.appendingPathComponent($0).path)?.modificationDate }.max()
    }

    public static func inspect(_ url: URL) -> App {
        let info = Plist.read(url.appendingPathComponent("Contents/Info.plist"))
        let bundleID = info?["CFBundleIdentifier"] as? String
        let name = (info?["CFBundleDisplayName"] as? String) ?? url.deletingPathExtension().lastPathComponent
        let spotlight = Spotlight.lastUsedDate(url.path)
        let clues = bundleID.flatMap { usageClues(bundleID: $0, name: name) }
        let last = [spotlight, clues].compactMap { $0 }.max()
        return App(url: url, name: name, bundleID: bundleID, lastActivity: last,
                   fromSpotlight: spotlight != nil && spotlight == last,
                   dateAdded: Spotlight.date(url.path, kMDItemDateAdded),
                   fromAppStore: exists(url.appendingPathComponent("Contents/_MASReceipt/receipt").path))
    }

    public func scan(settings: ScanSettings) async throws -> CategoryResult {
        let now = Date()
        let limit = settings.unusedAppDays
        let running = await MainActor.run { Set(NSWorkspace.shared.runningApplications.compactMap(\.bundleIdentifier)) }
        let policy = PathPolicy(excluded: settings.excludedPaths)

        func age(_ d: Date) -> Int { Int(now.timeIntervalSince(d)) / 86400 }

        let unused = Self.bundles().filter { policy.allows($0, roots: allowedRoots) }.map(Self.inspect).filter { app in
            if let id = app.bundleID,
               Self.neverListed.contains(id) || id.hasPrefix(Self.webAppPrefix) || running.contains(id) { return false }
            if let last = app.lastActivity { return age(last) >= limit }
            // Nessun indizio d'uso: si propone solo se è installata da abbastanza tempo.
            return app.dateAdded.map { age($0) >= limit } ?? true
        }

        let sizes = await SizeCalculator.allocatedBytes(unused.map(\.url))
        let items = zip(unused, sizes).map { app, size in
            let note: String = switch (app.lastActivity, app.fromSpotlight) {
            case (nil, _): "nessun uso registrato" + (app.dateAdded.map { " · installata il \($0.formatted(date: .abbreviated, time: .omitted))" } ?? "")
            case (_, true): "ultimo uso secondo Spotlight"
            case (_, false): "data stimata da preferenze e container"
            }
            return CleanupItem(
                categoryID: id, title: app.name, url: app.url, kind: "app",
                sizeBytes: size ?? 0, lastActivity: app.lastActivity,
                safety: .userOwned,
                confidence: app.fromSpotlight ? .sure : .uncertain,
                action: .reportOnly,
                note: note + (app.fromAppStore ? " · si riscarica dall'App Store" : "") + " · si disinstalla con AppCleaner"
            )
        }.sorted { $0.sizeBytes > $1.sizeBytes }

        let total = items.reduce(0) { $0 + $1.sizeBytes }
        let summary = items.isEmpty
            ? "Nessuna app ferma da oltre \(limit) giorni"
            : "\(items.count) app non aperte da oltre \(limit) giorni, \(ByteFormat.string(total))"
        var notes = ["Solo elenco: per disinstallarle usa AppCleaner, che toglie anche i file collegati. Non conteggiate nel recuperabile."]
        if NSWorkspace.shared.urlForApplication(withBundleIdentifier: Self.appCleanerBundleID) == nil {
            notes.append("AppCleaner non è installato.")
        }
        return CategoryResult(id: id, title: title, summary: summary,
                              groups: [ItemGroup(id: id, title: title, items: items)],
                              notes: notes, threshold: nil, informational: true)
    }
}
