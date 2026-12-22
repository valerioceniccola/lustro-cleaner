import AppKit
import LustroCore
import SwiftUI

@main
struct LustroApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @State private var model = AppModel.shared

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
            CommandGroup(after: .appInfo) {
                Button("Controlla aggiornamenti…") { Updates.shared.check() }
                    .disabled(!Updates.shared.canCheck)
            }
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
        // Aperta da macOS al login: niente finestra e niente Dock, resta in background per il controllo
        // automatico e le notifiche. Aperta da te: finestra normale. `--background` fa lo stesso a mano, per le prove.
        let inBackground = (Self.launchedAsLoginItem || CommandLine.arguments.contains("--background"))
            && ScanSettings.load().autoCheck
        NSApp.setActivationPolicy(inBackground ? .accessory : .regular)
        if inBackground {
            DispatchQueue.main.async { Self.mainWindows.forEach { $0.close() } }
        } else {
            NSApp.activate()
        }
        Notifier.shared.setUp()
        // Finestra chiusa ma Lustro resta in background: via l'icona dal Dock. Si fa qui, sulla chiusura vera
        // della finestra, e non nelle viste SwiftUI, dove cambiare la politica fa ridisegnare tutto in un ciclo.
        NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: nil, queue: .main) { note in
            let isMain = (note.object as? NSWindow).map { ObjectIdentifier($0) }
            MainActor.assumeIsolated {
                guard let isMain, let window = NSApp.windows.first(where: { ObjectIdentifier($0) == isMain }),
                      window.identifier?.rawValue.contains("main") == true else { return }
                if AppModel.shared.settings.autoCheck { NSApp.setActivationPolicy(.accessory) }
            }
        }
        MainActor.assumeIsolated {
            let model = AppModel.shared
            Updates.shared.start()
            model.autoChecker.start(model)
            Task {
                await model.loadOrScan()
                await model.autoCheckIfDue()
            }
        }
    }

    /// macOS segnala con un Apple Event se l'app è stata aperta come elemento di login.
    static var launchedAsLoginItem: Bool {
        guard let event = NSAppleEventManager.shared().currentAppleEvent, event.eventID == kAEOpenApplication else { return false }
        return event.paramDescriptor(forKeyword: keyAEPropData)?.enumCodeValue == keyAELaunchedAsLogInItem
    }

    @MainActor static var mainWindows: [NSWindow] {
        NSApp.windows.filter { $0.identifier?.rawValue.contains("main") == true }
    }

    /// Doppio clic sull'app già aperta (dal Finder o da Spotlight) senza finestre: la riapre.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag { MainActor.assumeIsolated { AppModel.shared.open(URL(string: "lustro://overview")!) } }
        return true
    }

    /// Con il controllo automatico acceso Lustro resta aperta anche senza finestre. Si chiude del tutto con ⌘Q.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        !ScanSettings.load().autoCheck
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        MainActor.assumeIsolated { urls.forEach { AppModel.shared.open($0) } }
    }
}

@MainActor @Observable
final class AppModel {
    static let shared = AppModel()

    var report: ScanReport?
    /// La sezione da mostrare alla prossima apertura della finestra (menu, notifiche, link `lustro://`).
    var pendingSelection: SidebarItem?
    /// Apre la finestra principale; lo imposta una vista che ha accesso a `openWindow`.
    @ObservationIgnored var openMainWindow: (() -> Void)?
    @ObservationIgnored let autoChecker = AutoChecker()
    var progress: String?
    var settings = ScanSettings.load() {
        didSet { if settings != oldValue { settings.save() } }
    }
    var guided: GuidedSession?
    var showEmptyTrash = false
    /// La pulizia automatica dei package manager è in corso.
    private var isAutoCleaning = false
    /// Un'azione è in corso, o lo svuotamento del Cestino è aperto: un aggiornamento non può riavviare Lustro.
    var isCleaning: Bool { isAutoCleaning || showEmptyTrash || guided?.isWorking == true }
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

    var scheduleRule: ScheduleRule {
        ScheduleRule(weekday: settings.autoCheckDaily ? nil : settings.autoCheckWeekday, hour: settings.autoCheckHour)
    }
    var nextAutoCheck: Date { scheduleRule.next(after: AutoCheckDates.lastRun ?? AutoCheckDates.firstSeen) }

    /// `lustro://category/<id>`, `lustro://guided`, `lustro://update`, `lustro://overview`: porta alla sezione e apre la finestra.
    func open(_ url: URL) {
        guard url.scheme == "lustro" else { return }
        switch url.host() {
        case "category": pendingSelection = .category(url.lastPathComponent)
        case "guided":
            if guided == nil { startGuided() }
            pendingSelection = .guided
        default: pendingSelection = .overview
        }
        NSApp.setActivationPolicy(.regular)
        openMainWindow?()
        NSApp.activate()
        if url.host() == "update" { Updates.shared.check() }
    }

    /// Chiamato ogni ora e al risveglio: se è passato l'appuntamento, analizza e manda le notifiche.
    /// Non parte durante una pulizia, per non cambiare i dati sotto gli occhi.
    func autoCheckIfDue() async {
        guard settings.autoCheck, !isScanning, guided == nil,
              scheduleRule.isDue(now: Date(), lastRun: AutoCheckDates.lastRun, firstSeen: AutoCheckDates.firstSeen) else { return }
        let previous = report
        await scan()
        AutoCheckDates.lastRun = Date()
        guard let current = report else { return }

        // Al massimo una volta a settimana anche se l'analisi è quotidiana: pulire ogni notte vorrebbe dire riscaricare tutto.
        let cleanDue = AutoCheckDates.lastAutoClean.map { Date().timeIntervalSince($0) >= 7 * 86400 } ?? true
        if settings.autoCleanPackageManagers, cleanDue, let category = current.category("packageManagers") {
            AutoCheckDates.lastAutoClean = Date()
            // L'unica pulizia automatica consentita: le cache dei package manager con i comandi ufficiali.
            let runner = ActionRunner.forCategory(category.id, settings: settings, dryRun: settings.dryRun) { bundleID in
                !NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).isEmpty
            }
            let items = category.items.filter(\.preselected)
            isAutoCleaning = true
            let entries = await Task.detached { items.map(runner.execute) }.value
            isAutoCleaning = false
            try? log.append(entries)
            logChanged()
            let freed = entries.filter(\.isOK).reduce(0) { $0 + $1.bytes }
            if freed > 0 {
                await Notifier.shared.post([Notice(id: "auto.packageManagers",
                                                   title: settings.dryRun ? "Package manager (prova)" : "Cache dei package manager pulite",
                                                   body: "\(ByteFormat.string(freed))\(settings.dryRun ? " si libererebbero" : " liberati") con i comandi ufficiali.",
                                                   categoryID: "packageManagers")])
            }
        }

        let notices = NotificationPlanner.notices(previous: previous, current: current, settings: settings,
                                                  lastMonthlySummary: AutoCheckDates.lastMonthlySummary)
        if notices.contains(where: { $0.id == "forgotten.monthly" }) { AutoCheckDates.lastMonthlySummary = Date() }
        await Notifier.shared.post(notices)
    }

    func startGuided(only categoryID: String? = nil) {
        guard let report else { return }
        guided = GuidedSession(report: report, dryRun: settings.dryRun, only: categoryID)
    }

    /// Chiude la pulizia e torna da dove era partita: la categoria, o la Panoramica.
    func endGuided(rescan: Bool) {
        let single = guided?.singleCategory
        guided = nil
        pendingSelection = single.map(SidebarItem.category) ?? .overview
        guard rescan else { return }
        Task {
            if let single { await scan(section: .category(single)) } else { await scan() }
        }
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

    func makeNSView(context: Context) -> NSView { AutosaveView(name: name) }

    func updateNSView(_ nsView: NSView, context: Context) {}

    /// Il riquadro salvato si applica appena la vista entra nella finestra, prima che compaia a schermo:
    /// farlo dopo la fa vedere per un attimo nel posto sbagliato, con uno scatto.
    private final class AutosaveView: NSView {
        let name: String

        init(name: String) {
            self.name = name
            super.init(frame: .zero)
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { fatalError("non usato") }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard let window, window.frameAutosaveName != name else { return }
            window.setFrameUsingName(name)
            window.setFrameAutosaveName(name)
        }
    }
}
