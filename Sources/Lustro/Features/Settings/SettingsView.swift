import AppKit
import LustroCore
import SwiftUI

struct SettingsView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        Form {
            Section {
                Toggle(isOn: .constant(true)) {
                    Text("Modalità prova")
                    Text("Mostra cosa verrebbe fatto senza toccare nessun file. Si potrà disattivare quando arriveranno le azioni reali.")
                }
                .disabled(true)

                Picker(selection: $model.settings.requiredBackupDays) {
                    ForEach([1, 3, 7, 14], id: \.self) { Text("Più recente di \($0) \($0 == 1 ? "giorno" : "giorni")").tag($0) }
                } label: {
                    Text("Backup richiesto prima di pulire")
                    Text("Per residui e file tuoi. Le cache si puliscono comunque.")
                }

                LabeledContent {
                    Text("Sempre attivo").foregroundStyle(.secondary)
                } label: {
                    Label("Tutto ciò che non è cache finisce nel Cestino, mai eliminato direttamente", systemImage: "lock")
                }
            } header: { Text("Sicurezza") }

            Section {
                DaysStepper(title: "Progetti dormienti", subtitle: "Proposti se fermi da", value: $model.settings.dormantDays)
                DaysStepper(title: "Progetti già selezionati", subtitle: "Solo se fermi da", value: $model.settings.preselectDays)
                DaysStepper(title: "Download vecchi", subtitle: "Più vecchi di", value: $model.settings.downloadDays)
                DaysStepper(title: "File grandi dimenticati", subtitle: "Non aperti da", value: $model.settings.bigFileDays)
                DaysStepper(title: "App non usate", subtitle: "Non aperte da", value: $model.settings.unusedAppDays)
            } header: { Text("Regole") } footer: { Text("Valgono dalla prossima analisi.") }

            Section {
                ThresholdStepper(title: "Progetti dormienti", id: "dormantProjects", defaultGB: 5, settings: $model.settings)
                ThresholdStepper(title: "Package manager", id: "packageManagers", defaultGB: 5, settings: $model.settings)
                ThresholdStepper(title: "Cache delle app", id: "appCaches", defaultGB: 5, settings: $model.settings)
            } header: { Text("Soglie per categoria") } footer: {
                Text("Sopra soglia la categoria diventa arancione; oltre il doppio, rossa.")
            }

            Section {
                FolderList(title: "Dove cercare i progetti", empty: "Nessuna cartella: i progetti non vengono analizzati",
                           folders: $model.settings.projectRoots)
                FolderList(title: "Escluse, mai toccate", empty: "Nessuna cartella esclusa",
                           folders: $model.settings.excludedPaths)
            } header: { Text("Cartelle") }

            Section {
                Button("Ripristina le impostazioni predefinite") { model.settings = ScanSettings() }
            }
        }
        .formStyle(.grouped)
        .navigationTitle("Impostazioni")
    }
}

private struct DaysStepper: View {
    let title: String
    let subtitle: String
    @Binding var value: Int

    var body: some View {
        Stepper(value: $value, in: 7...3650, step: value < 30 ? 1 : 30) {
            Text(title)
            Text("\(subtitle) \(value) giorni")
        }
    }
}

private struct ThresholdStepper: View {
    let title: String
    let id: String
    let defaultGB: Int
    @Binding var settings: ScanSettings

    var body: some View {
        let value = Binding(
            get: { settings.thresholdsGB[id] ?? defaultGB },
            set: { settings.thresholdsGB[id] = $0 == defaultGB ? nil : $0 }
        )
        Stepper(value: value, in: 1...200) {
            LabeledContent(title) { Text("\(value.wrappedValue) GB").monospacedDigit() }
        }
    }
}

private struct FolderList: View {
    let title: String
    let empty: String
    @Binding var folders: [URL]
    @State private var chosen: URL?

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
            List(selection: $chosen) {
                if folders.isEmpty {
                    Text(empty).foregroundStyle(.secondary)
                }
                ForEach(folders, id: \.self) { url in
                    Text(Paths.short(url.path)).font(.callout.monospaced()).tag(url)
                }
            }
            .frame(height: 90)
            .listStyle(.bordered)
            HStack(spacing: 4) {
                Button { add() } label: { Image(systemName: "plus") }
                Button { if let chosen { folders.removeAll { $0 == chosen }; self.chosen = nil } } label: { Image(systemName: "minus") }
                    .disabled(chosen == nil)
            }
            .buttonStyle(.borderless)
        }
    }

    private func add() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = true
        panel.directoryURL = Paths.home
        guard panel.runModal() == .OK else { return }
        for url in panel.urls where !folders.contains(url) { folders.append(url) }
    }
}
