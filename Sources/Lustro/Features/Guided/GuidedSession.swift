import AppKit
import LustroCore
import SwiftUI

enum GuidedStep: Hashable {
    case safety
    case category(String)
    case summary
}

/// Cosa si può fare con una voce in questo momento, secondo le regole del §1.
enum Availability: Equatable {
    case selectable
    /// L'app collegata è aperta: la voce si salta (§1.6).
    case needsClosedApp(String)
    /// Non è ricreabile e manca un backup recente (§1.7).
    case needsBackup
    /// File dell'utente: solo una voce alla volta, mai in blocco (§1.2).
    case oneAtATime
    /// Solo informativa o protetta.
    case reportOnly
    /// L'utente l'ha già tolta da sé (§5.5).
    case removedByUser
    /// Già fatta in questa sessione.
    case done
}

struct StepOutcome {
    var entries: [LogEntry] = []
    var skipped = false
}

/// Una pulizia guidata, dallo step 0 al riepilogo. La modalità (prova o reale) si fissa all'inizio
/// e non cambia a metà, anche se nel frattempo si toccano le Impostazioni.
@MainActor @Observable
final class GuidedSession {
    static let categoryOrder = ["dormantProjects", "packageManagers", "appCaches", "leftovers", "forgottenFiles"]

    let steps: [GuidedStep]
    var index = 0
    /// Voci selezionate, per `CleanupItem.key`.
    var selected: Set<String>
    var outcomes: [String: StepOutcome] = [:]
    /// Voci tolte a mano dall'utente e verificate, per categoria.
    var manual: [String: [CleanupItem]] = [:]
    var runningBundleIDs: Set<String> = []
    private var doneKeys: Set<String> = []
    let dryRun: Bool
    /// Mentre esegue le azioni di uno step: la vista si blocca e mostra l'avanzamento.
    private(set) var isWorking = false
    private(set) var workProgress: String?

    /// Pulizia di una sola categoria, aperta dal suo dettaglio: stessi controlli, senza gli altri step.
    let singleCategory: String?

    init(report: ScanReport, dryRun: Bool, only categoryID: String? = nil) {
        self.dryRun = dryRun
        self.singleCategory = categoryID
        if let categoryID {
            // Lo step Sicurezza serve dove ci sono app da chiudere.
            steps = (categoryID == "appCaches" ? [.safety] : []) + [.category(categoryID), .summary]
        } else {
            steps = [.safety] + Self.categoryOrder.filter { report.category($0) != nil }.map(GuidedStep.category) + [.summary]
        }
        selected = Set(report.categories.flatMap(\.items).filter(\.preselected).map(\.key))
        refreshRunningApps()
    }

    var current: GuidedStep { steps[index] }
    var categorySteps: [String] { steps.compactMap { if case .category(let id) = $0 { id } else { nil } } }

    func next() { index = min(index + 1, steps.count - 1) }
    func back() { index = max(index - 1, 0) }
    func go(to step: GuidedStep) { if let i = steps.firstIndex(of: step) { index = i } }

    func refreshRunningApps() {
        runningBundleIDs = Set(NSWorkspace.shared.runningApplications.compactMap(\.bundleIdentifier))
    }

    func availability(_ item: CleanupItem, isProtected: Bool, backup: BackupStatus) -> Availability {
        if doneKeys.contains(item.key) { return .done }
        if manual[item.categoryID]?.contains(where: { $0.key == item.key }) == true { return .removedByUser }
        if isProtected || item.action == .reportOnly || item.excludedFromTotal { return .reportOnly }
        if item.safety != .regenerable && !backup.allowsNonRegenerable { return .needsBackup }
        if item.safety == .userOwned { return .oneAtATime }
        if let bundleID = item.requiresClosedApp, runningBundleIDs.contains(bundleID) {
            return .needsClosedApp(Self.appName(bundleID))
        }
        return .selectable
    }

    static func appName(_ bundleID: String) -> String {
        NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).first?.localizedName
            ?? NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID)?.deletingPathExtension().lastPathComponent
            ?? bundleID
    }

    /// Le voci di una categoria selezionate e ancora selezionabili.
    func selectedItems(_ category: CategoryResult, backup: BackupStatus) -> [CleanupItem] {
        category.items.filter { selected.contains($0.key) && availability($0, isProtected: false, backup: backup) == .selectable }
    }

    /// Esegue le azioni, una voce alla volta. Ogni voce viene ricontrollata subito prima (§5.3);
    /// in prova si fanno gli stessi controlli ma niente tocca il disco. Ogni esito va subito nel registro.
    func run(_ items: [CleanupItem], in category: CategoryResult, settings: ScanSettings, backup: BackupStatus, log: ActionLog) async {
        guard !isWorking, !items.isEmpty else { return }
        isWorking = true
        let runner = ActionRunner.forCategory(category.id, settings: settings, dryRun: dryRun,
                                              backupOK: backup.allowsNonRegenerable) { bundleID in
            !NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).isEmpty
        }
        var entries: [LogEntry] = []
        for (i, item) in items.enumerated() {
            workProgress = "\(dryRun ? "Simulo" : "Pulisco") \(i + 1) di \(items.count): \(item.title)"
            let entry = await Task.detached { runner.execute(item) }.value
            entries.append(entry)
            try? log.append([entry])
        }
        outcomes[category.id, default: StepOutcome()].entries += entries
        doneKeys.formUnion(items.map(\.key))
        selected.subtract(items.map(\.key))
        workProgress = nil
        isWorking = false
    }

    /// Vero se almeno un'azione reale è andata a buon fine: alla fine serve una nuova analisi.
    var changedDisk: Bool { okEntries.contains { !$0.dryRun } }

    func skip(_ categoryID: String) {
        outcomes[categoryID, default: StepOutcome()].skipped = true
    }

    /// §5.5: le voci che non esistono più le ha tolte l'utente. Si registrano una volta sola.
    func verifyManual(_ category: CategoryResult, log: ActionLog) {
        let known = Set((manual[category.id] ?? []).map(\.key))
        let removed = category.items.filter { !known.contains($0.key) && !doneKeys.contains($0.key) && ManualCheck.status($0) == .removed }
        guard !removed.isEmpty else { return }
        manual[category.id, default: []] += removed
        selected.subtract(removed.map(\.key))
        try? log.append(removed.map {
            LogEntry(category: category.id, item: $0.detail, action: "manual", bytes: $0.sizeBytes, result: "verified", dryRun: false)
        })
    }

    // MARK: Riepilogo

    var okEntries: [LogEntry] { outcomes.values.flatMap(\.entries).filter(\.isOK) }
    var manualBytes: Int64 { manual.values.flatMap { $0 }.reduce(0) { $0 + $1.sizeBytes } }
    var totalBytes: Int64 { okEntries.reduce(0) { $0 + $1.bytes } + manualBytes }

    var trashEntries: [LogEntry] { okEntries.filter { $0.action == "moveToTrash" || $0.action == "unloadAndTrash" } }
    var cacheEntries: [LogEntry] { okEntries.filter { $0.action == "emptyFolderContents" || $0.action == "officialCommand" } }

    func outcomeText(_ categoryID: String) -> String {
        let o = outcomes[categoryID] ?? StepOutcome()
        let ok = o.entries.filter(\.isOK).count
        let failed = o.entries.count - ok
        let manualCount = manual[categoryID]?.count ?? 0
        var parts: [String] = []
        if ok > 0 { parts.append("\(ok) \(ok == 1 ? "voce" : "voci")\(dryRun ? " (prova)" : "")") }
        if failed > 0 { parts.append("\(failed) saltat\(failed == 1 ? "a" : "e") o con errore, motivo nel Registro") }
        if manualCount > 0 { parts.append("\(manualCount) tolt\(manualCount == 1 ? "a" : "e") da te, verificat\(manualCount == 1 ? "a" : "e")") }
        if parts.isEmpty { return o.skipped ? "Saltato" : "Niente da fare" }
        return parts.joined(separator: " · ")
    }

    func outcomeBytes(_ categoryID: String) -> Int64 {
        (outcomes[categoryID]?.entries.filter(\.isOK).reduce(0) { $0 + $1.bytes } ?? 0)
            + (manual[categoryID]?.reduce(0) { $0 + $1.sizeBytes } ?? 0)
    }
}
