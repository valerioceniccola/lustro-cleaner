import LustroCore
import SwiftUI

enum SidebarItem: Hashable {
    case overview
    case category(String)
    case timeMachine
}

struct ContentView: View {
    @Environment(AppModel.self) private var model
    @State private var selection: SidebarItem? = .overview

    var body: some View {
        NavigationSplitView {
            List(selection: $selection) {
                Label("Panoramica", systemImage: "gauge.with.dots.needle.33percent").tag(SidebarItem.overview)

                Section("Categorie") {
                    ForEach(model.report?.categories ?? []) { c in
                        HStack {
                            Label(c.title, systemImage: CategoryStyle.icon(c.id))
                            Spacer()
                            Text(ByteFormat.string(c.displayBytes))
                                .font(.callout.monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                        .tag(SidebarItem.category(c.id))
                    }
                }

                Section("Altro") {
                    Label("Time Machine", systemImage: "clock.arrow.circlepath").tag(SidebarItem.timeMachine)
                }
            }
            .navigationSplitViewColumnWidth(min: 220, ideal: 250)
        } detail: {
            Group {
                switch selection {
                case .category(let id):
                    if let c = model.report?.category(id) { CategoryDetailView(category: c) }
                case .timeMachine:
                    TimeMachineView()
                default:
                    OverviewView(selection: $selection)
                }
            }
            .toolbar {
                ToolbarItem {
                    if model.isScanning {
                        HStack(spacing: 8) {
                            ProgressView().controlSize(.small)
                            Text(model.progress ?? "Analisi in corso…").font(.callout).foregroundStyle(.secondary)
                        }
                        .padding(.horizontal, 10)
                    } else {
                        Button { Task { await model.scan() } } label: {
                            Label("Analizza ora", systemImage: "arrow.clockwise")
                        }
                    }
                }
            }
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
