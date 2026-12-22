import AppKit
import LustroCore
import SwiftUI

enum SidebarItem: Hashable {
    case overview
    case guided
    case category(String)
    case timeMachine
    case log
    case settings
}

struct ContentView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openWindow) private var openWindow
    @State private var selection: SidebarItem? = .overview

    var body: some View {
        NavigationSplitView {
            List(selection: $selection) {
                Label("Panoramica", systemImage: "gauge.with.dots.needle.33percent").tag(SidebarItem.overview)
                Label("Pulizia guidata", systemImage: "wand.and.sparkles").tag(SidebarItem.guided)

                Section("Categorie") {
                    ForEach(model.report?.categories ?? []) { c in
                        HStack {
                            Label(c.title, systemImage: CategoryStyle.icon(c.id))
                            Spacer()
                            if model.isLoading(.category(c.id)) {
                                ProgressView().controlSize(.mini)
                            } else {
                                Text(ByteFormat.string(c.displayBytes))
                                    .font(.callout.monospacedDigit())
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .tag(SidebarItem.category(c.id))
                    }
                }

                Section("Altro") {
                    Label("Registro", systemImage: "list.bullet.rectangle").tag(SidebarItem.log)
                    Label("Impostazioni", systemImage: "gearshape").tag(SidebarItem.settings)
                }
            }
            .navigationSplitViewColumnWidth(min: 220, ideal: 250)
        } detail: {
            Group {
                switch selection {
                case .category(let id):
                    if let c = model.report?.category(id) {
                        CategoryDetailView(category: c).loading(model.isLoading(.category(id)))
                    }
                case .guided:
                    GuidedView(selection: $selection)
                case .log:
                    LogView()
                case .settings:
                    SettingsView()
                default:
                    OverviewView(selection: $selection)
                }
            }
            // Serve per riaprire la finestra dopo averla chiusa, da una notifica o facendo doppio clic sull'app.
            .onAppear { model.openMainWindow = { openWindow(id: "main") } }
            .sheet(isPresented: Bindable(model).showEmptyTrash) { EmptyTrashSheet().environment(model) }
            .onOpenURL { model.open($0) }
            .onChange(of: model.pendingSelection, initial: true) { _, section in
                if let section { selection = section; model.pendingSelection = nil }
            }
            .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
                let had = model.hasFullDiskAccess
                let now = Permissions.hasFullDiskAccess
                if now != had { model.hasFullDiskAccess = now }
                // Permesso appena concesso: si rifà l'analisi, così spariscono i "non leggibile".
                if !had && model.hasFullDiskAccess { Task { await model.scan() } }
            }
            .toolbar {
                if let version = Updates.shared.availableVersion {
                    ToolbarItem {
                        Button { Updates.shared.check() } label: {
                            Label("Aggiorna a \(version)", systemImage: "arrow.down.circle")
                                .labelStyle(.titleAndIcon)
                                .padding(.horizontal, 8)
                        }
                        .help("Mostra le novità e installa la nuova versione di Lustro")
                    }
                }
                // In ogni sezione: si vede sempre se Lustro sta solo simulando.
                if model.settings.dryRun {
                    ToolbarItem {
                        Button { selection = .settings } label: {
                            Label("Modalità prova", systemImage: "eye")
                                .labelStyle(.titleAndIcon)
                                .foregroundStyle(.blue)
                                .padding(.horizontal, 8)
                        }
                        .help("Lustro mostra cosa farebbe senza toccare nessun file. Si spegne in Impostazioni.")
                    }
                }
                ToolbarItem {
                    if [.guided, .log, .settings].contains(selection) && !model.isScanning {
                        EmptyView()
                    } else if model.isScanning {
                        HStack(spacing: 8) {
                            ProgressView().controlSize(.small)
                            Text(model.progress ?? "Analisi in corso…").font(.callout).foregroundStyle(.secondary)
                        }
                        .padding(.horizontal, 10)
                    } else {
                        let section = selection ?? .overview
                        Button { Task { await model.scan(section: section) } } label: {
                            Label(scanLabel(section), systemImage: "arrow.clockwise")
                                .labelStyle(.titleAndIcon)
                                .padding(.horizontal, 8)
                        }
                        .help(section == .overview ? "Analizza tutte le categorie" : "Analizza solo questa sezione")
                    }
                }
            }
        }
    }
}

extension ContentView {
    func scanLabel(_ section: SidebarItem) -> String {
        switch section {
        case .overview: "Analizza tutto"
        case .timeMachine: "Aggiorna"
        case .category: "Analizza di nuovo"
        default: "Analizza tutto"
        }
    }
}

enum CategoryStyle {
    static func icon(_ id: String) -> String {
        switch id {
        case "dormantProjects": "folder.badge.minus"
        case "packageManagers": "shippingbox"
        case "appCaches": "square.stack.3d.up"
        case "leftovers": "puzzlepiece.extension"
        case "forgottenFiles": "doc.questionmark"
        case "unusedApps": "app.dashed"
        default: "folder"
        }
    }
}
