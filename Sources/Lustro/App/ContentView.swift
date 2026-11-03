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
                    HStack {
                        Label("Time Machine", systemImage: "clock.arrow.circlepath")
                        Spacer()
                        if model.isLoading(.timeMachine) { ProgressView().controlSize(.mini) }
                    }
                    .tag(SidebarItem.timeMachine)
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
                case .timeMachine:
                    TimeMachineView().loading(model.isLoading(.timeMachine), label: "Leggo Time Machine…")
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
            .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
                let had = model.hasFullDiskAccess
                model.hasFullDiskAccess = Permissions.hasFullDiskAccess
                // Permesso appena concesso: si rifà l'analisi, così spariscono i "non leggibile".
                if !had && model.hasFullDiskAccess { Task { await model.scan() } }
            }
            .toolbar {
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
