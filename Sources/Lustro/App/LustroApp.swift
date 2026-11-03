import AppKit
import LustroCore
import SwiftUI

@main
struct LustroApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @State private var model = AppModel()

    var body: some Scene {
        Window("Lustro", id: "main") {
            ContentView()
                .environment(model)
                .environment(\.locale, Locale(identifier: "it_IT"))
                .frame(minWidth: 900, minHeight: 600)
                .background(WindowFrameAutosave(name: "LustroMainWindow"))
                .task { await model.loadOrScan() }
        }
        .defaultSize(width: 1100, height: 760)

        Settings {
            SettingsView()
                .environment(model)
                .environment(\.locale, Locale(identifier: "it_IT"))
                .frame(width: 620, height: 640)
        }
        .commands {
            CommandGroup(after: .newItem) {
                Button("Analizza ora") { Task { await model.scan() } }
                    .keyboardShortcut("r")
                    .disabled(model.isScanning)
            }
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        // Diagnostica: `open -a Lustro --args --fda-probe` scrive cosa riesce a leggere e chiude.
        if CommandLine.arguments.contains("--fda-probe") {
            let lines = Permissions.probe().map { "\($0.result)\t\($0.path)" } + ["hasFullDiskAccess=\(Permissions.hasFullDiskAccess)"]
            let out = Scanner.storeURL.deletingLastPathComponent().appendingPathComponent("fda-probe.txt")
            try? FileManager.default.createDirectory(at: out.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? lines.joined(separator: "\n").write(to: out, atomically: true, encoding: .utf8)
            exit(0)
        }
        // Avviata con `swift run` non è un bundle: serve per avere finestra e Dock.
        NSApp.setActivationPolicy(.regular)
        NSApp.activate()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}

@MainActor @Observable
final class AppModel {
    var report: ScanReport?
    var progress: String?
    var settings = ScanSettings.load() {
        didSet { if settings != oldValue { settings.save() } }
    }
    var guided: GuidedSession?
    var showEmptyTrash = false
    let log = ActionLog.standard
    /// Cambia a ogni scrittura nel registro, così la sua vista si ricarica.
    private(set) var logVersion = 0

    func logChanged() { logVersion += 1 }

    var backupStatus: BackupStatus {
        report.map { BackupStatus.check($0.timeMachine, maxAgeDays: settings.requiredBackupDays) } ?? .unknown
    }

    /// «Tieni»: la voce non viene più proposta. Si annulla dalle Impostazioni.
    func keep(_ item: CleanupItem) {
        if !settings.keptPaths.contains(item.key) { settings.keptPaths.append(item.key) }
        guard let category = report?.category(item.categoryID) else { return }
        report?.replace(category.removing(key: item.key))
        if let report { try? Scanner.save(report) }
    }

    func startGuided() {
        guard let report else { return }
        guided = GuidedSession(report: report, dryRun: settings.dryRun)
    }
    /// Senza questo permesso alcune voci risultano "non leggibile". Si ricontrolla quando l'app torna in primo piano.
    var hasFullDiskAccess = Permissions.hasFullDiskAccess
    /// Le sezioni in analisi in questo momento: la loro vista mostra il caricamento.
    private(set) var loading: Set<SidebarItem> = []

    var isScanning: Bool { !loading.isEmpty }
    var isScanningAll: Bool { loading.contains(.overview) }

    func isLoading(_ section: SidebarItem) -> Bool {
        loading.contains(section) || (section == .overview && isScanning)
    }

    func loadOrScan() async {
        if report == nil, let last = Scanner.loadLast() {
            report = last
        }
        if report == nil { await scan() }
    }

    func scan() async {
        guard !isScanning else { return }
        hasFullDiskAccess = Permissions.hasFullDiskAccess
        let settings = settings
        let ids = Scanner.categories(settings: settings).map(\.id)
        loading = Set(ids.map(SidebarItem.category) + [.overview, .timeMachine])
        progress = "Analisi in corso… 0 di \(ids.count)"
        let result = await Scanner.scanAll(settings: settings) { [weak self] finished in
            Task { @MainActor [weak self] in self?.finished(finished, total: ids.count) }
        }
        report = result
        try? Scanner.save(result)
        loading = []
        progress = nil
    }

    /// Una categoria è pronta: si mostra subito il nuovo risultato e si toglie il suo caricamento.
    private func finished(_ result: CategoryResult, total: Int) {
        guard loading.remove(.category(result.id)) != nil else { return }
        report?.replace(result)
        let done = total - loading.filter { if case .category = $0 { true } else { false } }.count
        progress = "Analisi in corso… \(done) di \(total)"
    }

    /// Rianalizza solo una sezione: una categoria o Time Machine. Dalle altre sezioni, o senza un'analisi alle spalle, fa tutto.
    func scan(section: SidebarItem) async {
        guard !isScanning else { return }
        guard report != nil else { return await scan() }
        switch section {
        case .category(let id):
            loading = [section]
            progress = "Analizzo \(report?.category(id)?.title ?? "la categoria")…"
            if let result = await Scanner.scan(categoryID: id, settings: settings) { report?.replace(result) }
        case .timeMachine:
            loading = [section]
            progress = "Leggo Time Machine…"
            report?.timeMachine = await Task.detached { TimeMachineStatus.read() }.value
        default:
            return await scan()
        }
        report?.disk = DiskInfo.root()
        if let report { try? Scanner.save(report) }
        loading = []
        progress = nil
    }
}

/// Mostra il contenuto attenuato con un indicatore sopra, mentre viene ricaricato.
struct LoadingOverlay: ViewModifier {
    let isLoading: Bool
    var label: String? = "Analisi in corso…"

    func body(content: Content) -> some View {
        content
            .opacity(isLoading ? 0.35 : 1)
            .allowsHitTesting(!isLoading)
            .overlay {
                if isLoading {
                    VStack(spacing: 8) {
                        ProgressView()
                        if let label { Text(label).font(.callout).foregroundStyle(.secondary) }
                    }
                    .padding(.horizontal, 18).padding(.vertical, 12)
                    .background(.regularMaterial, in: .rect(cornerRadius: 12))
                }
            }
            .animation(.easeInOut(duration: 0.2), value: isLoading)
    }
}

extension View {
    func loading(_ isLoading: Bool, label: String? = "Analisi in corso…") -> some View {
        modifier(LoadingOverlay(isLoading: isLoading, label: label))
    }
}

/// Ricorda posizione e dimensioni della finestra tra un avvio e l'altro.
struct WindowFrameAutosave: NSViewRepresentable {
    let name: String

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        DispatchQueue.main.async {
            guard let window = view.window else { return }
            // Imposta il nome e, se c'è un riquadro salvato, lo applica subito.
            window.setFrameUsingName(name)
            window.setFrameAutosaveName(name)
        }
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {}
}
