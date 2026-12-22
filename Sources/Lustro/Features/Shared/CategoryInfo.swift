import LustroCore
import SwiftUI

/// Cosa fa Lustro in ogni categoria: una riga sempre visibile e i dettagli dietro il pulsante ⓘ.
enum CategoryInfo {
    static func summary(_ id: String, settings: ScanSettings) -> String {
        switch id {
        case "dormantProjects":
            "Sposta nel Cestino le cartelle che si ricreano (node_modules, .next, .expo, ios/Pods, build) dei progetti fermi da oltre \(durationText(settings.dormantDays)). Il codice non viene mai toccato."
        case "packageManagers":
            "Lancia i comandi ufficiali di ogni strumento (npm, pnpm, CocoaPods, Homebrew…): sono loro a decidere cosa togliere. Lustro non cancella queste cartelle a mano."
        case "appCaches":
            "Svuota le cache delle app chiuse spostandone il contenuto nel Cestino. Le parti protette (brani offline, dati, versione in uso) non si toccano mai."
        case "leftovers":
            "File di app che sembrano disinstallate. Niente è selezionato: scegli tu voce per voce, e si spostano nel Cestino solo con un backup recente."
        case "forgottenFiles":
            "Elenca file tuoi grandi o vecchi. Solo da valutare, uno alla volta, mai in blocco."
        case "unusedApps":
            "Elenca le app non aperte da \(durationText(settings.unusedAppDays)). Non le disinstalla: per quello c'è AppCleaner."
        default: ""
        }
    }

    static func details(_ id: String, settings: ScanSettings) -> [(title: String, text: String)] {
        let common: [(String, String)] = [
            ("Ricontrollo prima di agire", "Subito prima di ogni azione Lustro verifica che la voce esista ancora, sia la stessa dell'analisi, sia dentro le cartelle permesse, che l'app collegata sia chiusa e che il peso non sia cambiato. Se qualcosa non torna, la salta e lo scrive nel Registro."),
            ("Mai toccati", "Sistema, Documenti, Scrivania, iCloud, Mail, Messaggi, Portachiavi, librerie di Foto e Musica, la home stessa e le cartelle escluse nelle Impostazioni."),
        ]
        switch id {
        case "dormantProjects":
            return [
                ("Dove cerca", "Solo nelle cartelle progetti delle Impostazioni (\(settings.projectRoots.map { Paths.short($0.path) }.joined(separator: ", "))). Non segue i link simbolici e non entra in cartelle nascoste, app e librerie di Foto e Musica. Quando trova una node_modules non scende dentro."),
                ("Cosa cerca", "node_modules, .next, .expo; Pods solo dentro ios; build solo dentro ios o android."),
                ("Quando un progetto è fermo", "Se cartella, package.json, .git/index e Podfile.lock non cambiano da almeno \(durationText(settings.dormantDays))."),
                ("Cosa è già selezionato", "Solo i progetti fermi da oltre \(durationText(settings.preselectDays)) e con un lockfile (package-lock.json, yarn.lock, pnpm-lock.yaml, Podfile.lock), che fa reinstallare le stesse versioni."),
                ("Cosa fa", "Sposta la cartella nel Cestino, da cui la recuperi con «Rimetti al suo posto». Il progetto e il suo codice restano dove sono."),
                ("Per riaverla", "npm install (o yarn, pnpm), pod install, oppure una build."),
                ("pnpm", "Con pnpm lo spazio reale torna dopo lo step Package manager, perché i file sono collegati allo store."),
            ] + common
        case "packageManagers":
            return [
                ("Regola fissa", "Qui Lustro tocca qualcosa solo in due casi: lancia il comando ufficiale dello strumento, che sa cosa togliere, oppure svuota una cartella dentro ~/Library/Caches, che macOS riserva a ciò che si ricrea. Configurazioni, impronte di sicurezza e tutto il resto non vengono mai toccati, e la regola si ricontrolla subito prima di agire."),
                ("npm", "npm cache clean --force: svuota ~/.npm, i pacchetti scaricati. Si riscaricano al prossimo install."),
                ("pnpm", "pnpm store prune: toglie dallo store solo i pacchetti che nessun progetto usa più."),
                ("Yarn", "yarn cache clean: svuota la cache dei pacchetti di Yarn."),
                ("Bun", "bun pm cache rm: svuota la cache di Bun."),
                ("CocoaPods", "pod cache clean --all: svuota la cache dei pod scaricati. I Pods dei progetti non si toccano."),
                ("Homebrew", "brew cleanup --prune=all: toglie i download e le versioni vecchie delle formule; quelle in uso restano. Lustro non aggiorna Homebrew."),
                ("Swift PM", "Non ha un comando: il contenuto della sua cache (~/Library/Caches/org.swift.swiftpm) va nel Cestino, solo con Xcode chiuso. La configurazione in ~/Library/org.swift.swiftpm non si tocca mai."),
                ("Come li lancia", "Senza passare dalla shell, con il percorso esatto del programma, e li ferma dopo 5 minuti. L'output finisce nel Registro, e lo spazio liberato è misurato prima e dopo."),
                ("Solo se installato", "Se lo strumento non è installato, la sua riga non compare."),
            ] + common
        case "appCaches":
            return [
                ("Come funziona", "Ogni app ha una regola con cosa si pulisce e cosa è protetto. La cartella della cache resta: ne sposta il contenuto nel Cestino. Solo ad app chiusa, altrimenti la voce si salta."),
                ("PhpStorm", "Cache delle versioni non più installate e agenti AI scaricati. Le impostazioni delle versioni vecchie solo con conferma. Mai la versione in uso."),
                ("Spotify", "La cache di riproduzione. Mai i brani scaricati per l'ascolto offline."),
                ("Claude", "Cache, Code Cache e GPUCache del browser interno. Mai la macchina virtuale, le sessioni e i dati."),
                ("Strumenti di sviluppo", "dotslash, Playwright (si riscarica con npx playwright install), Electron, Raspberry Pi Imager, aggiornamenti di UA Connect."),
                ("Expo", "Le copie scaricate di Expo Go, gli elenchi di versioni e la cache di Metro. Mai il login e i certificati in ~/.expo. La cartella .expo dei singoli progetti sta in Progetti dormienti."),
                ("Chrome", "Solo un avviso sul modello AI: si disattiva dalle impostazioni di Chrome, non conta nel totale."),
            ] + common
        case "leftovers":
            return [
                ("Come decide", "Confronta i file in Libreria con le app installate: le cartelle Applicazioni (anche le estensioni e gli helper dentro le app), la firma delle app, Spotlight e i programmi aperti."),
                ("LaunchAgents e LaunchDaemons", "Servizi che partono all'avvio e puntano a un programma che non esiste più. Prima li disattiva (launchctl bootout), poi li sposta nel Cestino. Per quelli in /Library macOS chiede la password."),
                ("Container", "Cartelle in ~/Library/Containers il cui identificativo non corrisponde a nessuna app installata. «Sicuri» se nemmeno lo sviluppatore ha altre app installate, altrimenti «incerti»."),
                ("Altri file in Libreria", "Group Containers, preferenze, stato delle finestre, dati di rete e web, cache e cartelle di Application Support: sempre «incerti», perché potrebbero appartenere a un'app rinominata o a un componente. Se c'è un'app dello stesso sviluppatore non vengono proposti."),
                ("Prudenza in più", "Non propone nulla di modificato negli ultimi \(LeftoversCategory.recentDays) giorni (vuol dire che qualcosa lo usa ancora), niente di Apple, niente sotto 1 MB tranne i servizi, e niente di ciò che gestiscono le altre categorie."),
                ("Cosa fa", "Sposta nel Cestino solo le voci che spunti tu, mai preselezionate, dopo una conferma con l'elenco, e solo con un backup di Time Machine recente."),
                ("Tieni", "«Tieni» toglie la voce dalle proposte per sempre. La rimetti da Impostazioni → Voci tenute."),
                ("Fare da te", "«Mostra nel Finder», sposti tu la cartella nel Cestino, poi «Verifica di nuovo»: Lustro la segna come tolta da te."),
            ]
        case "forgottenFiles":
            return [
                ("Download vecchi", "Elementi in Download non modificati da più di \(durationText(settings.downloadDays))."),
                ("File grandi", "File oltre 1 GB non aperti da \(durationText(settings.bigFileDays)), cercati con Spotlight in tutta la home tranne la Libreria."),
                ("Backup di iPhone e iPad", "Solo un avviso, con nome del dispositivo e data dell'ultimo backup."),
                ("Cosa fa", "Solo elenco. Al massimo «Sposta nel Cestino» una voce alla volta, mai in blocco, e solo con un backup di Time Machine recente."),
            ]
        case "unusedApps":
            return [
                ("Dove cerca", "In Applicazioni e ~/Applicazioni, anche nelle sottocartelle. Salta le app di sistema, Safari, AppCleaner, le web app di Safari e le app aperte."),
                ("Ultimo uso", "La data più recente tra quella di Spotlight e quella dei file che l'app aggiorna quando gira (preferenze, stato salvato, cache, container). Se viene solo da questi indizi, la voce è «incerta»."),
                ("Cosa fa", "Niente: è solo un elenco, non entra nel totale. «Apri in AppCleaner» passa l'app ad AppCleaner, che toglie anche i file collegati e chiede conferma."),
            ]
        default: return []
        }
    }
}

/// La riga «cosa fa Lustro» con il pulsante ⓘ per i dettagli.
struct CategoryInfoLine: View {
    @Environment(AppModel.self) private var model
    let categoryID: String
    @State private var showDetails = false

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text(CategoryInfo.summary(categoryID, settings: model.settings)).foregroundStyle(.secondary)
            Button { showDetails.toggle() } label: { Image(systemName: "info.circle") }
                .buttonStyle(.borderless)
                .help("Cosa fa Lustro, nel dettaglio")
                .popover(isPresented: $showDetails, arrowEdge: .bottom) {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 12) {
                            ForEach(CategoryInfo.details(categoryID, settings: model.settings), id: \.title) { d in
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(d.title).font(.headline)
                                    Text(d.text).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                                }
                            }
                        }
                        .padding(18)
                    }
                    .frame(width: 420)
                    .frame(maxHeight: 520)
                }
        }
    }
}

/// Da quando una voce è ferma. Per i residui la data esatta dell'ultima modifica, per verificare che sia roba vecchia.
func activityText(_ item: CleanupItem) -> String? {
    guard let date = item.lastActivity, let days = item.ageDays(now: Date()) else { return nil }
    if item.categoryID == "leftovers" {
        return "ultima modifica il \(date.formatted(date: .long, time: .omitted)) (\(durationAgo(days)))"
    }
    return "fermo da \(days) giorni"
}

private func durationAgo(_ days: Int) -> String {
    switch days {
    case 0: "oggi"
    case 1: "ieri"
    case ..<60: "\(days) giorni fa"
    case ..<730: "\(days / 30) mesi fa"
    default: "\(days / 365) anni fa"
    }
}

/// Cosa succede a una voce: «→ Cestino», «→ npm cache clean --force»…
func actionLabel(_ item: CleanupItem) -> String {
    switch item.action {
    case .moveToTrash: "→ Cestino"
    case .emptyFolderContents: "→ contenuto nel Cestino"
    case .officialCommand(let args): "→ \(args.joined(separator: " "))"
    case .unloadAndTrash: "→ disattiva e Cestino"
    case .reportOnly: "solo avviso"
    case .openSettings: "→ impostazioni dell'app"
    }
}
