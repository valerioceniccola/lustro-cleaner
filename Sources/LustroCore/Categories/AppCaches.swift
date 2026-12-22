import AppKit
import Foundation

/// Una regola dichiarativa per la cache di un'app (§4.3).
public struct AppCacheRule: Sendable {
    public let id: String
    public let title: String
    /// Se impostato, la regola vale solo se l'app è installata.
    public let bundleID: String?
    public let threshold: Int64?
    public let mustBeClosed: Bool
    /// Calcola cosa si può pulire e cosa è protetto, dato il percorso dell'app installata.
    public let resolve: @Sendable (_ appURL: URL?) -> (clean: [Target], protected: [Target])

    public struct Target: Sendable {
        public let title: String
        public let url: URL
        public let action: CleanupAction
        public let note: String?
        public let reportOnly: Bool
        /// Non è una cache (es. impostazioni di una versione vecchia): mai preselezionato, conferma voce per voce.
        public let safety: SafetyLevel

        public init(_ title: String, _ url: URL, action: CleanupAction = .emptyFolderContents, note: String? = nil,
                    reportOnly: Bool = false, safety: SafetyLevel = .regenerable) {
            self.title = title
            self.url = url
            self.action = reportOnly ? .reportOnly : action
            self.note = note
            self.reportOnly = reportOnly
            self.safety = safety
        }
    }
}

public enum AppCacheRules {
    static let lib = Paths.inHome("Library")

    public static var all: [AppCacheRule] { [phpStorm, spotify, claude, devTools, expo, chrome] }

    /// PhpStorm: si tengono solo le cartelle della versione installata.
    static let phpStorm = AppCacheRule(
        id: "phpstorm", title: "PhpStorm", bundleID: "com.jetbrains.PhpStorm",
        threshold: 2 * GB.one, mustBeClosed: true
    ) { appURL in
        let support = lib.appendingPathComponent("Application Support/JetBrains")
        let caches = lib.appendingPathComponent("Caches/JetBrains")
        // "2026.2.4" → "PhpStorm2026.2". Senza versione leggibile la regola non tocca nulla.
        guard let appURL,
              let version = Plist.string(appURL.appendingPathComponent("Contents/Info.plist"), "CFBundleShortVersionString")
        else { return ([], []) }
        let current = "PhpStorm" + version.split(separator: ".").prefix(2).joined(separator: ".")

        var clean: [AppCacheRule.Target] = []
        var protected: [AppCacheRule.Target] = []
        for base in [support, caches] {
            for dir in subdirectories(of: base) ?? [] where dir.lastPathComponent.hasPrefix("PhpStorm") {
                let where_ = base == support ? "Application Support" : "Caches"
                if dir.lastPathComponent == current {
                    protected.append(.init("Versione in uso (\(current)) · \(where_)", dir, note: "protetta"))
                } else if base == support {
                    // Impostazioni e plugin di una versione vecchia: non si ricreano, quindi si chiede conferma.
                    clean.append(.init("\(dir.lastPathComponent) · \(where_)", dir, action: .moveToTrash,
                                       note: "impostazioni di una versione non più installata", safety: .probablyUnused))
                } else {
                    clean.append(.init("\(dir.lastPathComponent) · \(where_)", dir, action: .moveToTrash,
                                       note: "cache di una versione non più installata"))
                }
            }
        }
        clean.append(.init("Agenti AI scaricati", caches.appendingPathComponent("acp-agents"), note: "si riscaricano se servono"))
        protected.append(.init("JetBrains/Daemon", caches.appendingPathComponent("Daemon"), note: "protetta"))
        return (clean, protected)
    }

    static let spotify = AppCacheRule(
        id: "spotify", title: "Spotify", bundleID: "com.spotify.client",
        threshold: 2 * GB.one, mustBeClosed: true
    ) { _ in
        ([.init("Cache di riproduzione", lib.appendingPathComponent("Caches/com.spotify.client"),
                note: "Spotify non permette di limitarla")],
         [.init("Brani scaricati per l'ascolto offline", lib.appendingPathComponent("Application Support/Spotify"), note: "protetti")])
    }

    static let claude = AppCacheRule(
        id: "claude", title: "Claude", bundleID: "com.anthropic.claudefordesktop",
        threshold: 1 * GB.one, mustBeClosed: true
    ) { _ in
        let base = lib.appendingPathComponent("Application Support/Claude")
        let clean = ["Cache", "Code Cache", "GPUCache"].map {
            AppCacheRule.Target($0, base.appendingPathComponent($0), note: "cache del browser interno (Electron)")
        }
        let protected = ["vm_bundles", "claude-code", "claude-code-vm", "IndexedDB", "Partitions"].map {
            AppCacheRule.Target($0, base.appendingPathComponent($0), note: "protetta")
        }
        return (clean, protected)
    }

    static let devTools = AppCacheRule(
        id: "devtools", title: "Strumenti di sviluppo", bundleID: nil,
        threshold: 1 * GB.one, mustBeClosed: false
    ) { _ in
        let caches = lib.appendingPathComponent("Caches")
        let list: [(String, String, String)] = [
            ("dotslash", "dotslash", "si riscarica da solo"),
            ("Playwright (browser)", "ms-playwright", "si riscaricano con npx playwright install"),
            ("Electron", "electron", "si riscarica al prossimo npm install"),
            ("Raspberry Pi Imager", "Raspberry Pi", "immagini di sistema scaricate, si riscaricano"),
            ("Aggiornamenti UA Connect", "com.uaudio.ua-connect.update", "installer già usati"),
        ]
        return (list.map { .init($0.0, caches.appendingPathComponent($0.1), note: $0.2) }, [])
    }

    /// Le cache di Expo, una per una. Mai `~/.expo` intera: lì stanno anche `state.json` (il login) e `codesigning`.
    static let expoCaches: [(title: String, name: String, note: String)] = [
        ("Expo Go per il simulatore iOS", "ios-simulator-app-cache", "si riscarica al prossimo avvio nel simulatore"),
        ("Expo Go per Android", "android-apk-cache", "si riscarica al prossimo avvio su Android"),
        ("Download di Expo Go", "expo-go", "si riscaricano se servono"),
        ("Elenco delle versioni", "versions-cache", "si riscarica da solo"),
        ("Schemi di configurazione", "schema-cache", "si riscaricano da soli"),
        ("Versioni dei moduli nativi", "native-modules-cache", "si riscaricano da sole"),
    ]

    static let expoHome = Paths.inHome(".expo")
    /// La cache del bundler, comune a tutti i progetti, nella cartella temporanea dell'utente.
    static let metroCache = FileManager.default.temporaryDirectory.appendingPathComponent("metro-cache")

    /// Le uniche cartelle fuori da ~/Library in cui la categoria può agire.
    static var expoRoots: [URL] { expoCaches.map { expoHome.appendingPathComponent($0.name) } + [metroCache] }

    static let expo = AppCacheRule(
        id: "expo", title: "Expo", bundleID: nil,
        threshold: 1 * GB.one, mustBeClosed: false
    ) { _ in
        // Metro si sposta intera: svuotarla lascerebbe nel Cestino 256 cartelle dal nome illeggibile.
        let metro = AppCacheRule.Target("Cache di Metro (bundler)", metroCache, action: .moveToTrash,
                                        note: "si ricrea: il primo avvio dei progetti sarà più lento")
        let downloads = expoCaches.map { AppCacheRule.Target($0.title, expoHome.appendingPathComponent($0.name), note: $0.note) }
        return (downloads + [metro],
                [.init("Login di Expo", expoHome.appendingPathComponent("state.json"), note: "protetto"),
                 .init("Certificati di firma", expoHome.appendingPathComponent("codesigning"), note: "protetti")])
    }

    /// Chrome: solo un avviso, fuori dal totale.
    static let chrome = AppCacheRule(
        id: "chrome", title: "Chrome", bundleID: "com.google.Chrome",
        threshold: nil, mustBeClosed: false
    ) { _ in
        let model = lib.appendingPathComponent("Application Support/Google/Chrome/OptGuideOnDeviceModel")
        return ([.init("Modello AI sul dispositivo", model,
                       note: "Se lo cancelli lo riscarica. Si disattiva dalle impostazioni di Chrome.", reportOnly: true)], [])
    }
}

/// 3 · Cache delle app.
public struct AppCachesCategory: CleanupCategory {
    public let id = "appCaches"
    public let title = "Cache delle app"
    /// 15 GB: la cache di Spotify da sola è spesso piena, sotto questa soglia la categoria resta «in ordine».
    public static let threshold: Int64 = 15 * GB.one
    public let rules: [AppCacheRule]

    public init(rules: [AppCacheRule] = AppCacheRules.all) { self.rules = rules }

    public var allowedRoots: [URL] {
        [Paths.inHome("Library/Caches"), Paths.inHome("Library/Application Support")] + AppCacheRules.expoRoots
    }

    public func scan(settings: ScanSettings) async throws -> CategoryResult {
        let policy = PathPolicy(excluded: settings.excludedPaths)
        let running = await MainActor.run { Set(NSWorkspace.shared.runningApplications.compactMap(\.bundleIdentifier)) }
        var groups: [ItemGroup] = []
        var notes: [String] = []

        for rule in rules {
            var appURL: URL?
            if let bundleID = rule.bundleID {
                appURL = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID)
                // Se la regola non trova l'app installata, non fa nulla.
                guard appURL != nil else { continue }
            }
            let (clean, protected) = rule.resolve(appURL)
            let isRunning = rule.mustBeClosed && rule.bundleID.map(running.contains) == true

            func items(_ targets: [AppCacheRule.Target], protected: Bool) async -> [CleanupItem] {
                // Le voci protette si mostrano soltanto: possono stare fuori dalle radici, dove non si può agire.
                let existing = targets.filter {
                    exists($0.url.path) && (protected ? !policy.isExcluded($0.url) : policy.allows($0.url, roots: allowedRoots))
                }
                let sizes = await SizeCalculator.allocatedBytes(existing.map(\.url))
                return zip(existing, sizes).compactMap { t, size in
                    guard let size else {
                        notes.append("\(rule.title): \(Paths.short(t.url.path)) non leggibile.")
                        return nil
                    }
                    return CleanupItem(
                        categoryID: id, title: t.title, url: t.url,
                        kind: rule.id, sizeBytes: size,
                        safety: t.safety,
                        action: protected ? .reportOnly : t.action,
                        requiresClosedApp: rule.mustBeClosed ? rule.bundleID : nil,
                        preselected: !protected && !t.reportOnly && !isRunning,
                        excludedFromTotal: protected || t.reportOnly,
                        note: t.note
                    )
                }
            }

            let cleanItems = await items(clean, protected: false)
            let protectedItems = await items(protected, protected: true)
            if cleanItems.isEmpty && protectedItems.isEmpty { continue }
            groups.append(ItemGroup(
                id: rule.id, title: rule.title,
                subtitle: isRunning ? "Aperta · chiudila per pulire" : nil,
                items: cleanItems, protected: protectedItems,
                threshold: rule.threshold,
                runningBundleID: isRunning ? rule.bundleID : nil
            ))
        }

        let summary = groups.filter { $0.totalBytes > 0 }.map(\.title).joined(separator: ", ")
        return CategoryResult(id: id, title: title, summary: summary.isEmpty ? "Nessuna cache rilevante" : summary,
                              groups: groups, notes: notes, threshold: settings.threshold(id, default: Self.threshold))
    }
}
