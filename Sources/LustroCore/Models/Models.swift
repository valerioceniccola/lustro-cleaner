import Foundation

public enum SafetyLevel: String, Codable, Sendable {
    case regenerable, probablyUnused, userOwned
}

public enum Confidence: String, Codable, Sendable {
    case sure, uncertain
}

public enum CleanupAction: Codable, Sendable, Hashable {
    case moveToTrash                       // default
    case emptyFolderContents               // cache delle app, contenuto → Cestino
    case officialCommand([String])         // es. ["pnpm", "store", "prune"]
    case unloadAndTrash(plist: URL)        // LaunchDaemon/Agent orfano (admin se in /Library)
    case reportOnly
    case openSettings(URL)                 // es. impostazioni di un'app

    /// La riga da copiare negli appunti per "Copia comando" (§5.5).
    public var commandLine: String? {
        if case .officialCommand(let args) = self { return args.joined(separator: " ") }
        return nil
    }

    /// Il nome dell'azione nel registro (§5.6).
    public var logName: String {
        switch self {
        case .moveToTrash: "moveToTrash"
        case .emptyFolderContents: "emptyFolderContents"
        case .officialCommand: "officialCommand"
        case .unloadAndTrash: "unloadAndTrash"
        case .reportOnly: "reportOnly"
        case .openSettings: "openSettings"
        }
    }

    /// Le azioni che mettono qualcosa nel Cestino (le altre svuotano cache o lanciano comandi).
    public var goesToTrash: Bool {
        switch self {
        case .moveToTrash, .unloadAndTrash: true
        default: false
        }
    }
}

/// Dati per la riconvalida prima di agire (§5.3). In M1 viene solo registrato.
public struct Fingerprint: Codable, Sendable, Hashable {
    public let modificationDate: Date?
    public let inode: UInt64?

    public init(modificationDate: Date?, inode: UInt64?) {
        self.modificationDate = modificationDate
        self.inode = inode
    }

    public static func of(_ url: URL?) -> Fingerprint {
        guard let url, let st = FileStat.lstat(url.path) else { return Fingerprint(modificationDate: nil, inode: nil) }
        return Fingerprint(modificationDate: st.modificationDate, inode: st.inode)
    }
}

public struct CleanupItem: Identifiable, Codable, Sendable {
    public let id: UUID
    public let categoryID: String
    public let title: String                      // "esempio"
    public let detail: String                     // "~/Developer/esempio"
    public let url: URL?
    public let kind: String                       // "node_modules", ".next", "Container"…
    public let sizeBytes: Int64                   // dimensione allocata reale
    public let lastActivity: Date?
    public let safety: SafetyLevel
    public let confidence: Confidence
    public let action: CleanupAction
    public let requiresClosedApp: String?         // bundle ID
    public let requiresAdmin: Bool
    public let preselected: Bool
    /// Escluso dal totale recuperabile (es. l'avviso su Chrome, le parti protette).
    public let excludedFromTotal: Bool
    /// Nota da mostrare sotto la voce (es. "protetta", "si riscarica se serve").
    public let note: String?
    public let fingerprint: Fingerprint           // per la riconvalida (§5.3)

    public init(
        categoryID: String,
        title: String,
        detail: String? = nil,
        url: URL?,
        kind: String,
        sizeBytes: Int64,
        lastActivity: Date? = nil,
        safety: SafetyLevel,
        confidence: Confidence = .sure,
        action: CleanupAction,
        requiresClosedApp: String? = nil,
        requiresAdmin: Bool = false,
        preselected: Bool = false,
        excludedFromTotal: Bool = false,
        note: String? = nil
    ) {
        self.id = UUID()
        self.categoryID = categoryID
        self.title = title
        self.detail = detail ?? url.map { Paths.short($0.path) } ?? ""
        self.url = url
        self.kind = kind
        self.sizeBytes = sizeBytes
        self.lastActivity = lastActivity
        self.safety = safety
        self.confidence = confidence
        self.action = action
        self.requiresClosedApp = requiresClosedApp
        self.requiresAdmin = requiresAdmin
        // Regola §1.2: probablyUnused e userOwned non sono mai preselezionati.
        self.preselected = safety == .regenerable && preselected
        self.excludedFromTotal = excludedFromTotal || action == .reportOnly
        self.note = note
        self.fingerprint = .of(url)
    }

    /// Identità stabile tra un'analisi e l'altra (l'`id` cambia a ogni analisi): serve per le selezioni.
    public var key: String { url?.path ?? "\(categoryID):\(kind):\(title)" }

    /// Giorni dall'ultima attività, arrotondati per difetto come nello script.
    public func ageDays(now: Date) -> Int? {
        lastActivity.map { Int(now.timeIntervalSince($0)) / 86400 }
    }
}

/// Un gruppo di voci dentro una categoria (es. una regola di Cache delle app).
public struct ItemGroup: Identifiable, Codable, Sendable {
    public var id: String
    public var title: String
    public var subtitle: String?
    public var items: [CleanupItem]
    /// Voci solo informative: mai pulibili, mostrate per contesto (es. parti protette).
    public var protected: [CleanupItem]
    public var threshold: Int64?
    public var runningBundleID: String?

    public init(id: String, title: String, subtitle: String? = nil, items: [CleanupItem], protected: [CleanupItem] = [], threshold: Int64? = nil, runningBundleID: String? = nil) {
        self.id = id
        self.title = title
        self.subtitle = subtitle
        self.items = items
        self.protected = protected
        self.threshold = threshold
        self.runningBundleID = runningBundleID
    }

    public var totalBytes: Int64 { items.filter { !$0.excludedFromTotal }.reduce(0) { $0 + $1.sizeBytes } }
}

public struct CategoryResult: Identifiable, Codable, Sendable {
    public let id: String
    public let title: String
    public let summary: String
    public let groups: [ItemGroup]
    /// Messaggi informativi (es. "non leggibile", avvisi).
    public let notes: [String]
    public let threshold: Int64?
    /// Categoria solo informativa (es. App non usate): mostra un peso ma non entra nel recuperabile.
    public let informational: Bool
    public let scannedAt: Date

    public init(id: String, title: String, summary: String, groups: [ItemGroup], notes: [String] = [], threshold: Int64?,
                informational: Bool = false, scannedAt: Date = Date()) {
        self.id = id
        self.title = title
        self.summary = summary
        self.groups = groups
        self.notes = notes
        self.threshold = threshold
        self.informational = informational
        self.scannedAt = scannedAt
    }

    public var items: [CleanupItem] { groups.flatMap(\.items) }
    public var totalBytes: Int64 { groups.reduce(0) { $0 + $1.totalBytes } }

    /// Lo stesso risultato senza una voce (es. dopo «Tieni»).
    public func removing(key: String) -> CategoryResult {
        CategoryResult(id: id, title: title, summary: summary,
                       groups: groups.map { g in
                           var g = g
                           g.items.removeAll { $0.key == key }
                           return g
                       },
                       notes: notes, threshold: threshold, informational: informational, scannedAt: scannedAt)
    }

    /// Il peso da mostrare: per le categorie informative è la somma di tutte le voci.
    public var displayBytes: Int64 { informational ? items.reduce(0) { $0 + $1.sizeBytes } : totalBytes }

    public enum Status: String, Sendable { case ok, above, farAbove, attention, info }

    /// Stato della card in Panoramica: sopra soglia, molto sopra (oltre il doppio).
    public var status: Status {
        if informational { return .info }
        guard let threshold, threshold > 0 else {
            return items.contains { $0.safety == .probablyUnused } ? .attention : .ok
        }
        if totalBytes >= threshold * 2 { return .farAbove }
        if totalBytes >= threshold { return .above }
        return .ok
    }
}

public struct ScanSettings: Codable, Sendable, Equatable {
    public var projectRoots: [URL]
    public var dormantDays: Int
    public var preselectDays: Int
    public var bigFileDays: Int
    public var downloadDays: Int
    public var unusedAppDays: Int
    public var excludedPaths: [URL]
    /// Backup di Time Machine richiesto prima di agire su voci non ricreabili (§1.7).
    public var requiredBackupDays: Int
    /// Modalità prova (§1.8). In M2 è sempre attiva: non esistono ancora azioni reali.
    public var dryRun: Bool
    /// Soglie in GB scelte dall'utente, per ID di categoria. Senza voce vale quella predefinita.
    public var thresholdsGB: [String: Int]
    /// Voci segnate «Tieni»: non vengono più proposte (§4.4).
    public var keptPaths: [String]

    // Barra dei menu, controllo periodico e notifiche (M5).
    public var showMenuBar: Bool
    public var autoCheck: Bool
    /// Vero: ogni giorno all'ora scelta. Falso: una volta a settimana, nel giorno scelto.
    public var autoCheckDaily: Bool
    /// Giorno della settimana come in `Calendar` (1 = domenica, 2 = lunedì…).
    public var autoCheckWeekday: Int
    public var autoCheckHour: Int
    public var notifyOnlyAboveThreshold: Bool
    /// L'unica pulizia automatica consentita: le cache dei package manager, con i comandi ufficiali (§4.2). Spenta di default.
    public var autoCleanPackageManagers: Bool

    public init(
        projectRoots: [URL] = [Paths.home.appendingPathComponent("Developer")],
        dormantDays: Int = 60,
        preselectDays: Int = 180,
        bigFileDays: Int = 180,
        downloadDays: Int = 90,
        unusedAppDays: Int = 180,
        excludedPaths: [URL] = [],
        requiredBackupDays: Int = 3,
        dryRun: Bool = true,
        thresholdsGB: [String: Int] = [:],
        keptPaths: [String] = [],
        showMenuBar: Bool = true,
        autoCheck: Bool = true,
        autoCheckDaily: Bool = true,
        autoCheckWeekday: Int = 2,
        autoCheckHour: Int = 4,
        notifyOnlyAboveThreshold: Bool = true,
        autoCleanPackageManagers: Bool = false
    ) {
        self.projectRoots = projectRoots
        self.dormantDays = dormantDays
        self.preselectDays = preselectDays
        self.bigFileDays = bigFileDays
        self.downloadDays = downloadDays
        self.unusedAppDays = unusedAppDays
        self.excludedPaths = excludedPaths
        self.requiredBackupDays = requiredBackupDays
        self.dryRun = dryRun
        self.thresholdsGB = thresholdsGB
        self.keptPaths = keptPaths
        self.showMenuBar = showMenuBar
        self.autoCheck = autoCheck
        self.autoCheckDaily = autoCheckDaily
        self.autoCheckWeekday = autoCheckWeekday
        self.autoCheckHour = autoCheckHour
        self.notifyOnlyAboveThreshold = notifyOnlyAboveThreshold
        self.autoCleanPackageManagers = autoCleanPackageManagers
    }

    /// Ogni campo mancante prende il valore predefinito, così le impostazioni salvate sopravvivono agli aggiornamenti.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = ScanSettings()
        projectRoots = try c.decodeIfPresent([URL].self, forKey: .projectRoots) ?? d.projectRoots
        dormantDays = try c.decodeIfPresent(Int.self, forKey: .dormantDays) ?? d.dormantDays
        preselectDays = try c.decodeIfPresent(Int.self, forKey: .preselectDays) ?? d.preselectDays
        bigFileDays = try c.decodeIfPresent(Int.self, forKey: .bigFileDays) ?? d.bigFileDays
        downloadDays = try c.decodeIfPresent(Int.self, forKey: .downloadDays) ?? d.downloadDays
        unusedAppDays = try c.decodeIfPresent(Int.self, forKey: .unusedAppDays) ?? d.unusedAppDays
        excludedPaths = try c.decodeIfPresent([URL].self, forKey: .excludedPaths) ?? d.excludedPaths
        requiredBackupDays = try c.decodeIfPresent(Int.self, forKey: .requiredBackupDays) ?? d.requiredBackupDays
        dryRun = try c.decodeIfPresent(Bool.self, forKey: .dryRun) ?? d.dryRun
        thresholdsGB = try c.decodeIfPresent([String: Int].self, forKey: .thresholdsGB) ?? d.thresholdsGB
        keptPaths = try c.decodeIfPresent([String].self, forKey: .keptPaths) ?? d.keptPaths
        showMenuBar = try c.decodeIfPresent(Bool.self, forKey: .showMenuBar) ?? d.showMenuBar
        autoCheck = try c.decodeIfPresent(Bool.self, forKey: .autoCheck) ?? d.autoCheck
        autoCheckWeekday = try c.decodeIfPresent(Int.self, forKey: .autoCheckWeekday) ?? d.autoCheckWeekday
        // Impostazioni salvate prima dell'analisi quotidiana: l'ora era quella del lunedì (10), si passa alla notte.
        let savedDaily = try c.decodeIfPresent(Bool.self, forKey: .autoCheckDaily)
        autoCheckDaily = savedDaily ?? d.autoCheckDaily
        autoCheckHour = savedDaily == nil ? d.autoCheckHour : try c.decodeIfPresent(Int.self, forKey: .autoCheckHour) ?? d.autoCheckHour
        notifyOnlyAboveThreshold = try c.decodeIfPresent(Bool.self, forKey: .notifyOnlyAboveThreshold) ?? d.notifyOnlyAboveThreshold
        autoCleanPackageManagers = try c.decodeIfPresent(Bool.self, forKey: .autoCleanPackageManagers) ?? d.autoCleanPackageManagers
    }

    public func threshold(_ categoryID: String, default value: Int64) -> Int64 {
        thresholdsGB[categoryID].map { Int64($0) * GB.one } ?? value
    }

    static let defaultsKey = "scanSettings"

    public static func load(from defaults: UserDefaults = .standard) -> ScanSettings {
        guard let data = defaults.data(forKey: defaultsKey),
              let settings = try? JSONDecoder().decode(ScanSettings.self, from: data) else { return ScanSettings() }
        return settings
    }

    public func save(to defaults: UserDefaults = .standard) {
        if let data = try? JSONEncoder().encode(self) { defaults.set(data, forKey: Self.defaultsKey) }
    }
}

public protocol CleanupCategory: Sendable {
    var id: String { get }
    var title: String { get }
    var allowedRoots: [URL] { get }        // fuori da qui: vietato
    func scan(settings: ScanSettings) async throws -> CategoryResult
}

public enum GB {
    public static let one: Int64 = 1 << 30
}
