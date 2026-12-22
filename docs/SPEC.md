# Lustro — specifiche per lo sviluppo

App macOS nativa e personale per pulire il Mac **con criterio**, organizzata per categorie. Ha una pulizia guidata a step, un controllo notturno in background e notifiche quando una categoria supera la sua soglia.

- **Script di riferimento:** `mac-report.sh`, in sola lettura. È la versione da Terminale della fase di analisi, già provata sul Mac reale: la logica di scansione dell'app deve dare gli stessi risultati.

---

## 1. Regola numero uno: non cancellare roba che serve

Ogni scelta tecnica deriva da qui. In caso di dubbio, l'app **non fa nulla** e lo segnala.

1. **Si pulisce solo quello che si può ricreare.** Tutto il resto viene segnalato, e decide l'utente.
2. **Tre livelli di sicurezza**, ognuno con un trattamento fisso:

   | Livello | Esempi | Trattamento |
   |---|---|---|
   | `regenerable` | cache, `node_modules`, `Pods`, build | Si può pulire. È preselezionato solo se rispetta le regole della categoria |
   | `probablyUnused` | residui di app, versioni vecchie di un IDE, runtime | Solo con conferma voce per voce, **mai preselezionato** |
   | `userOwned` | file grandi, Download, backup | Solo elenco. Al massimo si sposta una voce alla volta nel Cestino, mai in blocco |

3. **Niente viene eliminato direttamente.**
   - Le cache dei package manager si puliscono **solo con i comandi ufficiali** (`npm cache clean --force`, `pnpm store prune`, `pod cache clean --all`, `brew cleanup --prune=all`).
   - Tutto il resto va nel Cestino con `FileManager.trashItem(at:resultingItemURL:)`, così è ripristinabile.
   - Eccezione: le cartelle di cache delle app (es. `~/Library/Caches/com.spotify.client`) possono essere svuotate del contenuto. Anche in questo caso, prima scelta il Cestino.
   - Unica azione definitiva: **«Svuota il Cestino…»**, solo su richiesta esplicita (Panoramica o riepilogo della pulizia guidata). Svuota tutto, come il Finder: `~/.Trash` e `/Volumes/*/.Trashes/<uid>`, solo elementi direttamente dentro quelle cartelle. Prima mostra numero, peso e gli elementi in uso (con `lsof`, e l'app che li tiene): questi si saltano, a meno che l'utente non scelga di forzarli, e in quel caso si tolgono anche i blocchi (`chflags nouchg`, `chmod u+w`, mai seguendo i link). Conferma esplicita, «è definitivo». In modalità prova non elimina nulla. Ogni elemento va nel registro con `"action":"emptyTrash"`.
4. **Prima l'analisi, poi un secondo controllo.** Si agisce solo su voci comparse nell'ultima analisi e confermate dall'utente. Subito prima di ogni azione si ricontrolla la voce (vedi §5.3), e se qualcosa non torna la si salta.
5. **Solo percorsi conosciuti.** Ogni categoria dichiara le cartelle radice in cui può operare. Fuori da queste l'app non legge e non scrive, e non esistono ricerche generiche tipo "tutto ciò che è grande".
6. **App chiuse.** La cache di un'app si tocca solo se l'app non è in esecuzione (`NSWorkspace.shared.runningApplications`).
7. **Backup.** Prima di agire su voci `probablyUnused` o `userOwned` serve un backup di Time Machine più recente di N giorni (default 3). Senza backup quegli step vengono bloccati. Le voci `regenerable` si possono pulire comunque.
8. **Modalità prova attiva di default.** In questa modalità l'app mostra cosa farebbe e non tocca nulla. La disattiva l'utente dalle Impostazioni.
9. **Registro.** Ogni azione viene registrata: cosa, quando, dimensione, dove è finita.
10. **L'utente può sempre fare da sé.** Ogni voce, in ogni schermata e categoria (protette e solo informative comprese), ha il pulsante **Mostra nel Finder**. Per i comandi ufficiali c'è anche **Copia comando**, per lanciarlo nel Terminale. Vedi §5.5.

---

## 2. Cosa resta fuori (lo fanno già altri strumenti)

- Tutto Xcode (simulatori e runtime, DerivedData, DeviceSupport, Archives, cache) → **SimCleaner**
- Disinstallazione delle app → **AppCleaner**
- Cache e log di sistema, script di manutenzione, Spotlight → **OnyX**
- Android, Gradle, Docker → non usati (si possono aggiungere in futuro come categorie)

---

## 3. Stack e architettura

- **Swift 6, SwiftUI**, macOS 26 o successivo (va bene alzare il minimo se serve).
- **Non sandboxed**, firmata con **Developer ID** e notarizzata, fuori dall'App Store: la sandbox impedisce di leggere `~/Library` e le altre app.
- **Accesso completo al disco** obbligatorio. Al primo avvio un onboarding spiega perché serve e apre la pagina giusta con `x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles`. Senza questo permesso le sezioni interessate mostrano "non leggibile", come fa lo script.
- **Avvio al login**: `SMAppService.mainApp`. Aperta al login (Apple Event `keyAELaunchedAsLogInItem`) parte in background, senza finestra e senza icona nel Dock.
- **Controllo periodico**: `NSBackgroundActivityScheduler` (ogni giorno alle 4:00 di default, con tolleranza; se il Mac dorme parte al risveglio; si può scegliere una volta a settimana), con l'app che resta aperta in background anche a finestra chiusa. Si chiude del tutto con ⌘Q.
- **Notifiche**: `UserNotifications`, con azioni "Apri" e "Più tardi". Il deep link `lustro://category/<id>` apre direttamente la categoria.
- **Operazioni da amministratore** (rare: LaunchDaemons in `/Library`): nella v1 si usa `NSAppleScript` con `do shell script "…" with administrator privileges`, con i comandi costruiti solo da percorsi validati. Niente helper privilegiato per ora.
- **Persistenza**: impostazioni in `UserDefaults` / `@AppStorage`. Ultima analisi e registro in `~/Library/Application Support/Lustro/` (`last-scan.json`, `log.jsonl`).

### Moduli suggeriti

```
Lustro/
  App/                 LustroApp, AppDelegate, deep link
  Core/
    Models/            CleanupItem, CategoryResult, SafetyLevel, CleanupAction
    Safety/            SafetyGuard, PathPolicy, Revalidator, BackupChecker, RunningAppsChecker
    Scanning/          SizeCalculator, ProjectScanner, BundleIndex
    Actions/           TrashAction, CommandAction, AdminAction
    Log/               ActionLog (JSON Lines)
  Categories/
    DormantProjects/   (1)
    PackageManagers/   (2)
    AppCaches/         (3) + AppCacheRules (una regola per app)
    Leftovers/         (4)
    ForgottenFiles/    (5)
    UnusedApps/        (6, solo elenco)
    TimeMachine/       (solo informativa)
  Features/
    Overview/          Panoramica
    Guided/            Pulizia guidata (step 0 → 6)
    CategoryDetail/
    Settings/
  Tests/
```

### Modelli principali

```swift
enum SafetyLevel { case regenerable, probablyUnused, userOwned }
enum Confidence  { case sure, uncertain }

enum CleanupAction {
    case moveToTrash                       // default
    case emptyFolderContents               // cache delle app, contenuto → Cestino
    case officialCommand([String])         // es. ["pnpm", "store", "prune"]
    case unloadAndTrash(plist: URL)        // LaunchDaemon/Agent orfano (admin se in /Library)
    case reportOnly
    case openSettings(URL)                 // es. impostazioni di un'app
}

struct CleanupItem: Identifiable, Codable {
    let id: UUID
    let categoryID: String
    let title: String                      // "esempio"
    let detail: String                     // "~/Developer/esempio"
    let url: URL?
    let kind: String                       // "node_modules", ".next", "Container"…
    let sizeBytes: Int64                   // dimensione allocata reale
    let lastActivity: Date?
    let safety: SafetyLevel
    let confidence: Confidence
    let action: CleanupAction
    let requiresClosedApp: String?         // bundle ID
    let requiresAdmin: Bool
    let preselected: Bool
    let fingerprint: Fingerprint           // per la riconvalida (§5.3)
}

protocol CleanupCategory {
    var id: String { get }
    var title: String { get }
    var allowedRoots: [URL] { get }        // fuori da qui: vietato
    func scan(settings: Settings) async throws -> [CleanupItem]
}
```

---

## 4. Le categorie (ordine della pulizia guidata)

L'ordine conta: i Progetti vengono prima dei Package manager perché `pnpm store prune` libera spazio solo dopo che sono state tolte le `node_modules` che usavano lo store.

### 1 · Progetti dormienti — `regenerable`
- **Dove**: le cartelle progetti indicate nelle impostazioni (default `~/Developer`).
- **Cosa**: `node_modules`, `.next`, `.expo`, `ios/Pods` (solo se la cartella padre si chiama `ios`), `ios/build` e `android/build` (solo con quella cartella padre).
- **Esclusioni nella scansione**: cartelle nascoste, `*.app`, pacchetti di Foto/Musica/Final Cut, e qualsiasi cartella nella lista di esclusione. Quando trova un target smette di scendere (equivalente di `-prune`), quindi niente `node_modules` annidate.
- **Età del progetto**: la data di modifica più recente tra la cartella del progetto, `package.json`, `.git/index`, `ios/Podfile.lock`.
- **Regole**: proposti i progetti fermi da più di 60 giorni. **Preselezionati** solo quelli fermi da più di 180 **e** con un lockfile che fissa le versioni da reinstallare: `package-lock.json`, `yarn.lock`, `pnpm-lock.yaml`, `bun.lock(b)` nel progetto o nelle cartelle sopra (monorepo, senza uscire dalla cartella progetti), `ios/Podfile.lock` per i Pods. Senza lockfile la voce è `uncertain` e mai preselezionata. `ios/build` e `android/build` non ne hanno bisogno.
- **Azione**: `moveToTrash`.
- **Nota da mostrare**: con pnpm lo spazio reale liberato è minore, perché i file sono collegati allo store. Lo recupera lo step 2.
- **Soglia notifica**: 5 GB.

### 2 · Cache dei package manager — `regenerable`
| Tool | Misura | Azione |
|---|---|---|
| npm | `~/.npm` | `npm cache clean --force` |
| pnpm | `~/Library/pnpm/store` | `pnpm store prune` |
| Yarn | `~/Library/Caches/Yarn`, `~/.yarn/berry/cache` | `yarn cache clean` |
| CocoaPods | `~/Library/Caches/CocoaPods` | `pod cache clean --all` |
| Swift PM | `~/Library/Caches/org.swift.swiftpm` (solo con Xcode chiuso) | `moveToTrash` del contenuto. `~/Library/org.swift.swiftpm` non si tocca: è configurazione e impronte di sicurezza |
| Homebrew | `brew --cache` | `brew cleanup --prune=all` (con `HOMEBREW_NO_AUTO_UPDATE=1`) |

- **Regola fissa**: si tocca qualcosa solo se l'azione è il comando ufficiale dello strumento **oppure** la cartella sta dentro `~/Library/Caches` (mai la cartella `Caches` stessa). Tutto il resto viene escluso nell'analisi e rifiutato di nuovo dal `Revalidator` subito prima di agire.
- Se il tool non è installato, la riga non compare.
- I tool si cercano anche in `/opt/homebrew/bin` e in `~/.nvm`/`~/.volta`, perché un'app avviata dal Finder non eredita il `PATH` della shell.
- Questa è l'unica categoria che si può impostare come **pulizia automatica** (opzione nelle impostazioni, spenta di default).
- **Soglia**: 5 GB.

### 3 · Cache delle app — regole per app
Ogni app ha una regola dichiarativa, in `AppCacheRules`, con: bundle ID, percorsi da pulire, percorsi **protetti**, soglia, e se deve essere chiusa.

| App | Si pulisce | Protetto (mai toccato) | Soglia |
|---|---|---|---|
| **PhpStorm** (`com.jetbrains.PhpStorm`) | `~/Library/Caches/JetBrains/PhpStorm<versione>` di **tutte le versioni tranne quella installata** (letta da `Info.plist` dell'app) e `~/Library/Caches/JetBrains/acp-agents`. Le cartelle `Application Support/JetBrains/PhpStorm<versione>` delle versioni vecchie contengono impostazioni e plugin, non si ricreano: `probablyUnused`, mai preselezionate | cartelle della versione installata, `JetBrains/Daemon` | 2 GB |
| **Spotify** (`com.spotify.client`) | contenuto di `~/Library/Caches/com.spotify.client` | `~/Library/Application Support/Spotify` (brani offline) | 2 GB |
| **Claude** (`com.anthropic.claudefordesktop`) | `~/Library/Application Support/Claude/Cache`, `Code Cache`, `GPUCache` | `vm_bundles`, `claude-code`, `claude-code-vm`, `IndexedDB`, `Partitions` | 1 GB |
| **Chrome** | solo avviso per `OptGuideOnDeviceModel`, che si disattiva dalle impostazioni di Chrome: `reportOnly`, escluso dal totale | tutto il profilo `Default` | — |
| **Strumenti dev** | `~/Library/Caches/dotslash`, `ms-playwright`, `electron`, `Raspberry Pi`, `com.uaudio.ua-connect.update` | — | 1 GB |
| **Expo** | in `~/.expo`: `ios-simulator-app-cache`, `android-apk-cache`, `expo-go`, `versions-cache`, `schema-cache`, `native-modules-cache`; `$TMPDIR/metro-cache` (spostata intera) | `~/.expo/state.json` (login), `~/.expo/codesigning` e tutto il resto di `~/.expo` | 1 GB |

- Il bundle ID di Claude va verificato sul Mac reale. Se una regola non trova l'app installata, la regola **non fa nulla**.
- Nella v1 le regole stanno nel codice. Più avanti potranno essere spostate in un file JSON, per aggiungere app senza ricompilare.
- **Soglia della categoria**: 15 GB.

### 4 · Residui di app — `probablyUnused`
**Indice delle app installate** (`BundleIndex`): bundle ID raccolti da `/Applications`, `~/Applications`, `/System/Applications`, `/Applications/Utilities` (scansione ricorsiva dei `.app` e dei loro `.appex`), più `mdfind "kMDItemContentType == 'com.apple.application-bundle'"`, più i processi in esecuzione. Non bisogna affidarsi solo a Spotlight.

Cosa controllare:
- **LaunchAgents/LaunchDaemons** in `~/Library/LaunchAgents`, `/Library/LaunchAgents`, `/Library/LaunchDaemons`: se `Program` o `ProgramArguments[0]` è un percorso assoluto che non esiste, è un orfano, con confidenza `sure`. Azione: `unloadAndTrash` (`launchctl bootout` e poi Cestino; serve l'amministratore se si trova in `/Library`).
- **Container** (`~/Library/Containers/<bundleID>`): si saltano `com.apple.*` e i nomi in formato UUID. Se né l'ID né il suo prefisso (senza l'ultimo componente) sono nell'indice → `sure`. Se l'app potrebbe essere stata rinominata o sostituita → `uncertain`.
- **Group Containers**: si confronta il team ID / group con le app installate. Nel dubbio sempre `uncertain`.
- **Preferences** (`~/Library/Preferences/<bundleID>.plist`), **Saved Application State**, **HTTPStorages**, **WebKit**, **Caches/<bundleID>**: stesso confronto per bundle ID.
- **Application Support/<NomeApp>**: confronto per nome, quindi **sempre `uncertain`**, e queste voci non sono selezionabili in blocco.
- Soglia minima per mostrare un residuo: 1 MB, tranne i LaunchAgents/LaunchDaemons, che si mostrano sempre.
- L'utente può segnare una voce come **"Tieni"**: da quel momento non viene più proposta (lista in Impostazioni).
- **Notifica**: a ogni nuovo residuo trovato.

### 5 · File dimenticati — `userOwned`
- File oltre 1 GB non aperti da più di 180 giorni (Spotlight: `kMDItemFSSize`, `kMDItemLastUsedDate`, oppure la data di modifica se manca), esclusa `~/Library`.
- Elementi in `~/Downloads` più vecchi di 90 giorni.
- Solo elenco, con "Mostra nel Finder" e "Sposta nel Cestino" una voce alla volta.
- Backup di iPhone/iPad in `~/Library/Application Support/MobileSync/Backup` (nome del dispositivo e data da `Info.plist`): `reportOnly`, avviso se più vecchi di 6 mesi.
- **Riepilogo mensile**, nessuna soglia.

### 6 · App non usate — `userOwned`, solo elenco
- **Dove**: i `.app` in `/Applications` e `~/Applications`, anche nelle sottocartelle (es. `Utilities`, `MAMP`), senza entrare nei bundle. Escluse le app di sistema (`/System`), Safari, AppCleaner, le app in esecuzione e le **web app di Safari** (`com.apple.Safari.WebApp.*`): i loro dati stanno nel container protetto di Safari e non c'è modo di sapere quando si usano.
- **Ultimo uso**: la data più recente tra `kMDItemLastUsedDate` e gli indizi nella Libreria (`Preferences/<bundleID>.plist`, `Saved Application State`, `Caches`, `HTTPStorages`, `WebKit`, `Application Support/<bundleID>` e `/<NomeApp>`, `Containers/<bundleID>`). Spotlight spesso non registra l'ultimo uso: se la data viene solo dagli indizi, la confidenza è `uncertain`.
- **Regola**: proposte le app ferme da più di 180 giorni (impostabile). Senza nessun indizio d'uso, solo se installate da più di 180 giorni (`kMDItemDateAdded`).
- **Azione**: `reportOnly`. Lustro **non propone mai di disinstallarle**: lo fa AppCleaner (§2). Ogni voce ha «Mostra nel Finder» e «Apri in AppCleaner», che passa l'app ad AppCleaner senza cancellare nulla.
- Il peso si mostra ma **non entra nel recuperabile**. Nessuna soglia, nessuna notifica.

### Time Machine — solo informativa
- Ultimo backup: `tmutil latestbackup` e data dal nome della cartella, oppure `tmutil listbackups`. Serve alla regola del §1.7.
- Snapshot locali: `tmutil listlocalsnapshots /`, con età e tipo. Avviso se ce ne sono più vecchi di qualche giorno (es. quelli lasciati dagli aggiornamenti del sistema).
- Nessun pulsante di pulizia.
- Funzione opzionale per la v2: controllare con `tmutil isexcluded` se le cartelle ricreabili sono escluse dal backup e proporre `tmutil addexclusion`, con conferma.

---

## 5. Dettagli tecnici delicati

### 5.1 Dimensioni
- Usare la dimensione **allocata** (`.totalFileAllocatedSizeKey`), non quella logica.
- Contare ogni inode una sola volta (`.fileResourceIdentifierKey`). Gli hardlink di pnpm altrimenti gonfiano i numeri.
- APFS clona i file, quindi lo spazio liberato reale può essere minore: mostrare "circa".
- Enumerazione parallela con `TaskGroup`, mostrando l'avanzamento ("misuro: …"). Lo script impiegava minuti su tutta la home: l'app deve restare reattiva.

### 5.2 Politica dei percorsi (`PathPolicy`)
- Ogni URL va standardizzato e risolto prima del confronto (`resolvingSymlinksInPath`), e deve stare dentro gli `allowedRoots` della sua categoria.
- I link simbolici non si seguono mai durante le scansioni. Un link non si sposta mai al posto della sua destinazione.
- Lista nera assoluta, mai toccata anche se finisse in un elenco per errore: `/System`, `/usr`, `/bin`, `/sbin`, `/Library/Apple`, `~/Library/Mobile Documents` (iCloud), `~/Library/Keychains`, `~/Library/Mail`, `~/Library/Messages`, le librerie di Foto e Musica, la cartella home stessa, `~/Documents`, `~/Desktop`.
- Le cartelle escluse dall'utente vincono su tutto.

### 5.3 Riconvalida prima di agire (`Revalidator`)
Per ogni voce, subito prima dell'azione:
1. il percorso esiste ancora e rispetta ancora la `PathPolicy`;
2. la data di modifica e l'inode sono quelli registrati nel `fingerprint` dell'analisi;
3. la regola d'età vale ancora (il progetto non è stato toccato nel frattempo);
4. l'app collegata è ancora chiusa;
5. la dimensione è entro ±10% di quella analizzata.

Se un controllo fallisce, la voce si **salta** e si registra "saltata: <motivo>". Non si chiede di nuovo conferma.

### 5.4 Comandi esterni
- Si eseguono con `Process`, con argomenti in array: mai una stringa passata alla shell.
- Percorso dell'eseguibile risolto e verificato. Timeout di 5 minuti. `stdout` e `stderr` finiscono nel registro.

### 5.5 Pulizia manuale: «Mostra nel Finder» e verifica
- **Mostra nel Finder** su ogni `CleanupItem` che ha un `url`: `NSWorkspace.shared.activateFileViewerSelecting([url])`, che apre la cartella padre con la voce selezionata. Per le voci senza file (es. un comando) mostra la cartella su cui agisce il comando (es. `~/.npm`).
- Per `officialCommand`: pulsante **Copia comando**, che copia negli appunti la riga esatta (es. `pnpm store prune`).
- Aprire il Finder non conta come azione, non richiede backup né app chiuse e funziona anche in modalità prova.
- **Verifica dopo una pulizia manuale**: alla riapertura della finestra, al pulsante «Verifica di nuovo» di ogni categoria e allo step successivo della pulizia guidata, Lustro ricontrolla le voci della scansione precedente:
  - la voce non esiste più → stato **«Tolta da te»**, la voce esce dal totale e nel registro finisce una riga `"action":"manual","result":"verified"` con i byte recuperati;
  - la voce è finita nel Cestino ed è ancora lì → stato «Nel Cestino», con l'avviso che lo spazio torna dopo lo svuotamento;
  - per i LaunchAgents/LaunchDaemons, verificare anche che il servizio non sia più caricato (`launchctl print`). Se il file è stato tolto ma il servizio è ancora attivo, avvisare: «Si disattiva al prossimo riavvio».
- La verifica è facoltativa: l'utente può ignorarla e la voce viene semplicemente aggiornata alla scansione successiva.

### 5.6 Registro
Una riga JSON per azione:
```json
{"date":"…","category":"dormantProjects","item":"~/Developer/…/node_modules","action":"moveToTrash","bytes":807403520,"result":"ok","trashURL":"…","dryRun":false}
```
Il registro si vede nell'app ("Registro") ed è esportabile.

---

## 6. Interfaccia (vedi il design)

1. **Panoramica**: barra laterale con le categorie e i loro pesi; spazio su disco (usato / recuperabile / libero); card per categoria con stato *In ordine* / *Sopra soglia* / *Molto sopra soglia*; banner della modalità prova; stato di Time Machine e prossimo controllo.
2. **Pulizia guidata**: stepper `0 Sicurezza → 1 Progetti → 2 Package manager → 3 Cache delle app → 4 Residui → 5 File dimenticati → 6 Riepilogo`. Le App non usate restano fuori dal percorso guidato: si consultano dalla loro categoria.
   - Step 0: backup, Accesso completo al disco, app aperte da chiudere (pulsante "Chiudi <App>" con `NSRunningApplication.terminate()`, mai `forceTerminate`). Le app lasciate aperte fanno saltare la loro regola.
   - In ogni step: elenco con checkbox e pulsante «Mostra nel Finder» su ogni riga, «Verifica di nuovo», preselezionato solo ciò che è sicuro, "Salta questo step", e il pulsante principale con il totale selezionato (con "(prova)" se la modalità prova è attiva).
   - Step 6: totale liberato, elementi nel Cestino e cache svuotate, dettaglio per step (incluse le voci «tolte da te, verificate»), nota sullo spazio che torna entro circa 24 ore per via degli snapshot.
3. **Dettaglio categoria**: la stessa lista, gestibile anche fuori dal percorso guidato: «Pulisci questa categoria…» apre solo quello step (più Sicurezza per Cache delle app) e il riepilogo, con le stesse regole.
4. **Impostazioni**: modalità prova, backup richiesto, controllo automatico, notifiche solo sopra soglia, avvio al login, soglie per categoria, cartelle progetti, esclusioni, voci "tenute".

Stile: macOS nativo (componenti SwiftUI standard, colori di sistema, SF Symbols). Il design è un riferimento per struttura e contenuti, non va copiato pixel per pixel.

---

## 7. Piano di lavoro

1. **M1 – Solo analisi.** Modelli, `SizeCalculator`, scanner di tutte le categorie in sola lettura, Panoramica e dettagli. Criterio di completamento: gli stessi numeri di `mac-report.sh` sul Mac reale.
2. **M2 – Pulizia guidata in modalità prova.** Tutti gli step e il riepilogo, senza nessuna azione reale. Il registro scrive le azioni con `"dryRun": true`.
3. **M3 – Azioni reali per `regenerable`.** `SafetyGuard`, `Revalidator`, Cestino, comandi ufficiali, controllo delle app aperte e del backup.
   - Fatto: le azioni passano da `FileOperations` (finta nei test); `Revalidator` confronta inode sempre e data di modifica solo per ciò che si sposta intero (le cartelle di cache cambiano data quando l'app scrive); tolleranza sul peso ±10% ma almeno 1 MB; per i comandi ufficiali il peso liberato si misura prima e dopo. La modalità della pulizia guidata si fissa all'avvio. In modalità reale le voci non `regenerable` restano solo in prova fino a M4.
   - Ogni categoria spiega cosa fa Lustro in una riga, con i dettagli dietro il pulsante ⓘ, e ogni voce mostra l'azione che riceverà.
4. **M4 – Residui e `probablyUnused`.** `BundleIndex`, LaunchAgents/LaunchDaemons con amministratore, lista "Tieni".
   - Fatto, con regole più prudenti: fuori dai Container tutto è `uncertain`; non si propone ciò che è stato modificato negli ultimi 30 giorni, ciò che è di Apple, ciò che gestiscono le altre categorie, né (fuori dai Container) ciò per cui è installata un'app dello stesso sviluppatore. Il `BundleIndex` guarda solo le cartelle dei bundle annidati (PlugIns, LoginItems, Helpers, XPCServices, Frameworks…, profondità 3) e legge team e gruppi dalla firma: circa 3 secondi.
   - Prima di agire: conferma con l'elenco delle voci; per i servizi si ricontrolla che il programma manchi ancora. In `/Library` si disattiva e si sposta con `do shell script … with administrator privileges`, con percorsi validati (solo `/Library/LaunchAgents|LaunchDaemons/<nome>.plist`).
   - I file dell'utente (File dimenticati) si spostano nel Cestino uno alla volta, con conferma e backup recente.
5. **M5 – Scheduler, notifiche, avvio al login.**
   - Fatto: chiudendo la finestra Lustro resta aperta in background e sparisce dal Dock. L'icona nella barra dei menu c'è stata e per ora è stata tolta: serve solo il controllo notturno. Controllo: `NSBackgroundActivityScheduler` ogni ora (tolleranza 10 minuti) chiede a `ScheduleRule` se è passato l'appuntamento (default lunedì alle 10); se il Mac era spento, parte alla prima occasione. Notifiche (`NotificationPlanner`): categorie sopra soglia, ogni nuovo residuo, riepilogo mensile dei file dimenticati; «Apri» porta a `lustro://category/<id>`, «Più tardi» la ripropone dopo 24 ore. Pulizia automatica dei package manager facoltativa, spenta di default, rispetta la modalità prova. Avvio al login con `SMAppService.mainApp`.
   - Analisi quotidiana: solo lettura, non sveglia il Mac, non parte durante una pulizia. Le notifiche di soglia partono solo quando la situazione peggiora (non ogni giorno finché resta sopra: lo stato si vede nella Panoramica); la pulizia automatica dei package manager resta al massimo settimanale e rispetta le app aperte.
   - Attenzione (SwiftUI): nei setter dei binding usati dalle scene si scrive solo se il valore cambia, e la politica di attivazione non si cambia nelle viste: altrimenti l'app si ridisegna all'infinito.

## 8. Test

- Test unitari su strutture di cartelle finte create in `FileManager.default.temporaryDirectory`: età, `-prune`, `ios/Pods`, symlink, hardlink, esclusioni, lista nera.
- `PathPolicy` e `Revalidator` vanno coperti al 100%: è qui che si decide se un file si può toccare.
- **Nessun test esegue azioni sulla home reale.** Le azioni reali passano da un protocollo `FileOperations` con un'implementazione finta nei test.
- Prima di disattivare la modalità prova: almeno due settimane di analisi automatiche con il registro rivisto a mano.

