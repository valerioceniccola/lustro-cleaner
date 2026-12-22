import AppKit
import LustroCore
import SwiftUI

struct SettingsView: View {
    @Environment(AppModel.self) private var model
    @State private var confirmRealMode = false
    @State private var launchAtLogin = LoginItem.isEnabled

    var body: some View {
        @Bindable var model = model
        Form {
            Section {
                Toggle(isOn: Binding(
                    get: { model.settings.dryRun },
                    set: { on in if on { model.settings.dryRun = true } else { confirmRealMode = true } }
                )) {
                    Text("Modalità prova")
                    Text(model.settings.dryRun
                         ? "Mostra cosa verrebbe fatto senza toccare nessun file. Prima di spegnerla, rileggi il Registro di qualche pulizia in prova."
                         : "Spenta: le voci che si ricreano vanno davvero nel Cestino o si puliscono con i comandi ufficiali. Residui e file tuoi restano solo da valutare.")
                }
                .alert("Disattivare la modalità prova?", isPresented: $confirmRealMode) {
                    Button("Disattiva", role: .destructive) { model.settings.dryRun = false }
                    Button("Annulla", role: .cancel) {}
                } message: {
                    Text("Dalla prossima pulizia guidata Lustro agirà davvero, ma solo su ciò che si ricrea: cartelle dei progetti e cache nel Cestino, cache dei package manager con i loro comandi. Ogni voce viene ricontrollata subito prima, e la puoi recuperare dal Cestino.")
                }

                LabeledContent {
                    Text("Sempre attivo").foregroundStyle(.secondary)
                } label: {
                    Text("Niente viene eliminato direttamente")
                    Text("Tutto ciò che non è cache finisce nel Cestino, da cui si può recuperare.")
                }
            } header: { Text("Sicurezza") }

            Section {
                LabeledContent {
                    Image(systemName: model.backupStatus.allowsNonRegenerable ? "checkmark.circle.fill" : "exclamationmark.circle.fill")
                        .foregroundStyle(model.backupStatus.allowsNonRegenerable ? .green : .orange)
                } label: {
                    Text("Stato attuale")
                    Text(BackupText.status(model.backupStatus, requiredDays: model.settings.requiredBackupDays))
                }

                Picker(selection: $model.settings.requiredBackupDays) {
                    ForEach([1, 3, 7, 14], id: \.self) { Text("Fatto al massimo \($0) \($0 == 1 ? "giorno" : "giorni") fa").tag($0) }
                } label: {
                    Text("Backup richiesto")
                    Text("Residui di app e file tuoi non si ricreano: Lustro li tocca solo se l'ultimo backup è abbastanza recente, così puoi sempre recuperarli. Cache e cartelle ricreabili si puliscono comunque.")
                }
            } header: { Text("Backup di Time Machine") }

            Section {
                Toggle(isOn: $model.settings.autoCheck) {
                    Text("Analizza in background")
                    Text(model.settings.autoCheck
                         ? "Prossima analisi \(model.nextAutoCheck.formatted(date: .complete, time: .shortened)). Solo lettura, non tocca nulla. Non sveglia il Mac: se dorme, parte al risveglio. Chiudendo la finestra Lustro resta attiva in background, senza icone; con ⌘Q si chiude del tutto e l'analisi si ferma."
                         : "Spento: Lustro analizza solo quando lo chiedi tu, e chiudendo la finestra si chiude.")
                }
                if model.settings.autoCheck {
                    Picker("Frequenza", selection: $model.settings.autoCheckDaily) {
                        Text("Ogni giorno").tag(true)
                        Text("Una volta a settimana").tag(false)
                    }
                    if !model.settings.autoCheckDaily {
                        Picker("Giorno", selection: $model.settings.autoCheckWeekday) {
                            ForEach([2, 3, 4, 5, 6, 7, 1], id: \.self) { Text(Calendar.current.weekdaySymbols[$0 - 1].capitalized).tag($0) }
                        }
                    }
                    Picker("Ora", selection: $model.settings.autoCheckHour) {
                        ForEach(0...23, id: \.self) { Text(String(format: "%02d:00", $0)).tag($0) }
                    }
                }
                Toggle(isOn: $model.settings.notifyOnlyAboveThreshold) {
                    Text("Notifica solo sopra soglia")
                    Text("Avvisa quando una categoria supera la soglia, non ogni giorno finché ci resta. I nuovi residui e il riepilogo mensile dei file dimenticati arrivano comunque.")
                }
                Toggle(isOn: $model.settings.autoCleanPackageManagers) {
                    Text("Pulisci da solo le cache dei package manager")
                    Text("Al massimo una volta a settimana, dopo l'analisi in background, lancia i comandi ufficiali (npm, pnpm, CocoaPods, Homebrew…). Rispetta la modalità prova. È l'unica pulizia automatica.")
                }
                .disabled(!model.settings.autoCheck)
                Toggle(isOn: Binding(get: { launchAtLogin }, set: { LoginItem.set($0); launchAtLogin = LoginItem.isEnabled })) {
                    Text("Apri Lustro al login")
                    Text(launchAtLogin
                         ? "Parte in background, senza finestra e senza icone: il controllo automatico continua anche dopo un riavvio."
                         : "Spento: dopo un riavvio il controllo automatico si ferma finché non riapri Lustro.")
                }
            } header: { Text("Controllo automatico") }

            Section {
                DaysPicker(title: "Progetti dormienti", subtitle: "Proposti se fermi da almeno",
                           value: $model.settings.dormantDays, options: [30, 60, 90, 180, 365])
                DaysPicker(title: "Progetti già selezionati", subtitle: "Spuntati in partenza se fermi da almeno",
                           value: $model.settings.preselectDays, options: [90, 180, 365, 730])
                DaysPicker(title: "Download vecchi", subtitle: "Elementi in Download più vecchi di",
                           value: $model.settings.downloadDays, options: [30, 60, 90, 180, 365])
                DaysPicker(title: "File grandi dimenticati", subtitle: "File oltre 1 GB non aperti da",
                           value: $model.settings.bigFileDays, options: [90, 180, 365, 730])
                DaysPicker(title: "App non usate", subtitle: "App non aperte da",
                           value: $model.settings.unusedAppDays, options: [90, 180, 365, 730])
            } header: { Text("Regole") } footer: { Text("Valgono dalla prossima analisi.") }

            Section {
                ThresholdPicker(title: "Progetti dormienti", id: "dormantProjects", defaultGB: 5, settings: $model.settings)
                ThresholdPicker(title: "Package manager", id: "packageManagers", defaultGB: 5, settings: $model.settings)
                ThresholdPicker(title: "Cache delle app", id: "appCaches", defaultGB: 15, settings: $model.settings)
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
                if model.settings.keptPaths.isEmpty {
                    Text("Nessuna. Usa «Tieni» su un residuo per non vederlo più proposto.").foregroundStyle(.secondary)
                }
                ForEach(model.settings.keptPaths, id: \.self) { path in
                    HStack {
                        Text(Paths.short(path)).font(.callout.monospaced()).lineLimit(1).truncationMode(.middle)
                        Spacer()
                        Button("Proponi di nuovo") { model.settings.keptPaths.removeAll { $0 == path } }
                            .controlSize(.small)
                    }
                }
            } header: { Text("Voci tenute") } footer: { Text("Valgono dalla prossima analisi.") }

            Section {
                if Updates.isAvailable {
                    Toggle(isOn: Binding(get: { Updates.shared.automaticallyChecks }, set: { Updates.shared.automaticallyChecks = $0 })) {
                        Text("Controlla da sola se c'è una nuova versione")
                        Text("All'avvio e ogni 4 ore, su GitHub. Prima di installare, Lustro ti chiede sempre.")
                    }
                }
                LabeledContent {
                    if Updates.isAvailable {
                        Button("Controlla ora") { Updates.shared.check() }.disabled(!Updates.shared.canCheck)
                    }
                } label: {
                    Text("Versione \(Updates.currentVersion)")
                    if !Updates.isAvailable {
                        Text("Compilata sul Mac: gli aggiornamenti arrivano solo alla versione scaricata da GitHub.")
                    } else if let version = Updates.shared.availableVersion {
                        Text("È disponibile la \(version).")
                    }
                }
            } header: { Text("Aggiornamenti") }

            Section {
                Button("Ripristina le impostazioni predefinite") { model.settings = ScanSettings() }
            }
        }
        .formStyle(.grouped)
        .navigationTitle("Impostazioni")
    }
}

/// Durata leggibile: 60 → "2 mesi", 365 → "1 anno".
func durationText(_ days: Int) -> String {
    switch days {
    case 365: "1 anno"
    case let d where d % 365 == 0: "\(d / 365) anni"
    case 30: "1 mese"
    case let d where d % 30 == 0: "\(d / 30) mesi"
    case 1: "1 giorno"
    default: "\(days) giorni"
    }
}

private struct DaysPicker: View {
    let title: String
    let subtitle: String
    @Binding var value: Int
    let options: [Int]

    var body: some View {
        // Un valore scelto in passato e non tra le opzioni resta visibile.
        let all = Array(Set(options + [value])).sorted()
        Picker(selection: $value) {
            ForEach(all, id: \.self) { Text(durationText($0)).tag($0) }
        } label: {
            Text(title)
            Text("\(subtitle) \(durationText(value))")
        }
    }
}

private struct ThresholdPicker: View {
    let title: String
    let id: String
    let defaultGB: Int
    @Binding var settings: ScanSettings

    var body: some View {
        let value = Binding(
            get: { settings.thresholdsGB[id] ?? defaultGB },
            set: { settings.thresholdsGB[id] = $0 == defaultGB ? nil : $0 }
        )
        let all = Array(Set([1, 2, 3, 5, 10, 15, 20, 30, 50, value.wrappedValue])).sorted()
        Picker(title, selection: value) {
            ForEach(all, id: \.self) { Text("\($0) GB").tag($0) }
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
