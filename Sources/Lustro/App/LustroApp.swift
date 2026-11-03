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
                .task { await model.loadOrScan() }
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
        // Avviata con `swift run` non è un bundle: serve per avere finestra e Dock.
        NSApp.setActivationPolicy(.regular)
        NSApp.activate()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}

@MainActor @Observable
final class AppModel {
    var report: ScanReport?
    var isScanning = false
    var progress: String?
    private var scannedCount = 0
    var settings = ScanSettings()

    func loadOrScan() async {
        if report == nil, let last = Scanner.loadLast() {
            report = last
        }
        if report == nil { await scan() }
    }

    func scan() async {
        guard !isScanning else { return }
        isScanning = true
        let settings = settings
        let total = Scanner.categories(settings: settings).count
        scannedCount = 0
        progress = "Analisi in corso… 0 di \(total)"
        let result = await Scanner.scanAll(settings: settings) { _ in
            Task { @MainActor [weak self] in
                guard let self, self.isScanning else { return }
                self.scannedCount += 1
                self.progress = "Analisi in corso… \(self.scannedCount) di \(total)"
            }
        }
        report = result
        try? Scanner.save(result)
        isScanning = false
        progress = nil
    }

    /// Rianalizza solo una sezione: una categoria o Time Machine. Senza un'analisi completa alle spalle, fa tutto.
    func scan(section: SidebarItem) async {
        guard !isScanning else { return }
        guard var updated = report else { return await scan() }
        isScanning = true
        switch section {
        case .category(let id):
            progress = "Analizzo \(updated.category(id)?.title ?? "la categoria")…"
            if let result = await Scanner.scan(categoryID: id, settings: settings) { updated.replace(result) }
        case .timeMachine:
            progress = "Leggo Time Machine…"
            updated.timeMachine = await Task.detached { TimeMachineStatus.read() }.value
        case .overview:
            isScanning = false
            return await scan()
        }
        updated.disk = DiskInfo.root()
        report = updated
        try? Scanner.save(updated)
        isScanning = false
        progress = nil
    }
}
