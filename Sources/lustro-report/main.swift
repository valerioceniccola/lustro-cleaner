// lustro-report — la stessa analisi di tools/mac-report.sh, calcolata con LustroCore.
// L'output ha lo stesso formato dello script, così i due si possono confrontare con `diff`.
// In fondo aggiunge il riepilogo per categoria, come lo mostra l'app.
//
// Uso:  swift run lustro-report [giorni] [cartella-progetti]
//       swift run lustro-report --only <id-categoria>     (es. unusedApps: solo quella categoria, voce per voce)

import AppKit
import Foundation
import LustroCore

if let i = CommandLine.arguments.firstIndex(of: "--only"), i + 1 < CommandLine.arguments.count {
    let id = CommandLine.arguments[i + 1]
    let settings = ScanSettings()
    guard let category = Scanner.categories(settings: settings).first(where: { $0.id == id }) else {
        print("Categoria sconosciuta: \(id). Disponibili: \(Scanner.categories(settings: settings).map(\.id).joined(separator: ", "))")
        exit(1)
    }
    let result = try await category.scan(settings: settings)
    print("== \(result.title) — \(result.summary) ==")
    for n in result.notes { print("  · \(n)") }
    for g in result.groups {
        for item in g.items + g.protected {
            let age = item.ageDays(now: Date()).map { "\($0) gg" } ?? "—"
            print(String(format: "  %10@  %8@  %@%@", ByteFormat.string(item.sizeBytes) as NSString, age as NSString,
                         item.title as NSString, (item.note.map { "  (\($0))" } ?? "") as NSString))
        }
    }
    exit(0)
}

if CommandLine.arguments.contains("--load-last") {
    let dec = JSONDecoder()
    dec.dateDecodingStrategy = .iso8601
    do {
        let r = try dec.decode(ScanReport.self, from: Data(contentsOf: Scanner.storeURL))
        print("OK: versione \(r.version), \(r.categories.count) categorie")
    } catch {
        print("Errore: \(error)")
    }
    exit(0)
}

if CommandLine.arguments.contains("--bundle-index") {
    let start = Date()
    let index = BundleIndex.build()
    print("BundleIndex: \(index.bundleIDs.count) bundle ID, \(index.teamIDs.count) team, \(index.appGroups.count) gruppi, \(index.names.count) nomi in \(String(format: "%.1f", Date().timeIntervalSince(start))) s")
    exit(0)
}

// Prova della pulizia su una categoria: stessi controlli dell'app, nessuna azione sul disco.
if let i = CommandLine.arguments.firstIndex(of: "--prova"), i + 1 < CommandLine.arguments.count {
    let id = CommandLine.arguments[i + 1]
    let settings = ScanSettings.load()
    guard let result = await Scanner.scan(categoryID: id, settings: settings) else { print("Categoria sconosciuta: \(id)"); exit(1) }
    let runner = ActionRunner.forCategory(id, settings: settings, dryRun: true) { bundleID in
        !NSWorkspace.shared.runningApplications.filter { $0.bundleIdentifier == bundleID }.isEmpty
    }
    let items = result.items.filter { !$0.excludedFromTotal }
    print("== Prova: \(result.title), \(items.count) voci ==")
    for item in items {
        let e = runner.execute(item)
        print(String(format: "  %10@  %@  %@", ByteFormat.string(e.bytes) as NSString, e.result as NSString, Paths.short(e.item) as NSString))
    }
    exit(0)
}

let args = CommandLine.arguments
let days = args.count > 1 ? Int(args[1]) ?? 60 : 60
let projDir = args.count > 2 ? URL(fileURLWithPath: (args[2] as NSString).expandingTildeInPath) : Paths.inHome("Developer")
let bigDays = 180, dlDays = 90
let home = Paths.home
let now = Date()
let settings = ScanSettings(projectRoots: [projDir], dormantDays: days, bigFileDays: bigDays, downloadDays: dlDays)

// ---------- helper, come nello script ----------
func human(_ kb: Int64) -> String { ByteFormat.script(kilobytes: kb) }
func kb(_ bytes: Int64) -> Int64 { (bytes + 1023) / 1024 }
func title(_ s: String) { print("\n== \(s) ==") }
func note(_ s: String) { print("  \(s)") }
func row(_ label: String, _ value: String) {
    // printf "%-58s %12s": la larghezza conta i byte, come in bash.
    let pad = max(0, 58 - label.utf8.count)
    let vpad = max(0, 12 - value.utf8.count)
    print("  " + label + String(repeating: " ", count: pad) + " " + String(repeating: " ", count: vpad) + value)
}
var total: Int64 = 0
@MainActor func show(_ label: String, _ url: URL) {
    guard FileManager.default.fileExists(atPath: url.path) || FileStat.lstat(url.path) != nil else { return }
    if let k = SizeCalculator.kilobytes(url) { row(label, human(k)); total += k } else { row(label, "non leggibile") }
}
struct Line { let kb: Int64; let col: String; let text: String }
func printSorted(_ lines: [Line], _ hdr: String, _ max: Int) {
    // `sort -t TAB -k1,1 -rn`: a parità di dimensione decide il confronto dell'intera riga, al contrario.
    let sorted = lines.sorted {
        if $0.kb != $1.kb { return $0.kb > $1.kb }
        return "\($0.kb)\t\($0.col)\t\($0.text)".utf8.lexicographicallyPrecedes("\($1.kb)\t\($1.col)\t\($1.text)".utf8) == false
    }
    for l in sorted.prefix(max) {
        let a = human(l.kb), b = l.col + hdr
        print("  " + String(repeating: " ", count: Swift.max(0, 10 - a.utf8.count)) + a + "  "
              + String(repeating: " ", count: Swift.max(0, 8 - b.utf8.count)) + b + "  " + l.text)
    }
}
func dfHuman(_ bytes: Int64) -> String {
    let g = Double(bytes) / 1_073_741_824
    return g < 10 ? String(format: "%.1fGi", g) : String(format: "%.0fGi", g)
}

let df = DateFormatter(); df.dateFormat = "dd/MM/yyyy HH:mm"
print("Analisi Mac — \(df.string(from: now)) (Lustro)")
note("Solo lettura. Può richiedere qualche minuto.")
if let d = DiskInfo.root() { print("  Disco: \(dfHuman(d.usedBytes)) usati su \(dfHuman(d.totalBytes)), liberi \(dfHuman(d.freeBytes))") }

// =============================================================================
title("1. Cache dei package manager (si ricreano da sole)")
total = 0
show("Homebrew (download)", home.appendingPathComponent("Library/Caches/Homebrew"))
show("npm", home.appendingPathComponent(".npm"))
show("Yarn v1", home.appendingPathComponent("Library/Caches/Yarn"))
show("Yarn Berry", home.appendingPathComponent(".yarn/berry/cache"))
show("pnpm store", home.appendingPathComponent("Library/pnpm/store"))
show("Bun", home.appendingPathComponent(".bun/install/cache"))
show("CocoaPods", home.appendingPathComponent("Library/Caches/CocoaPods"))
show("Swift Package Manager (cache)", home.appendingPathComponent("Library/Caches/org.swift.swiftpm"))
show("Swift Package Manager", home.appendingPathComponent("Library/org.swift.swiftpm"))
show("Gradle", home.appendingPathComponent(".gradle/caches"))
row("TOTALE", human(total))

print()
note("Non sono cache, solo per riferimento:")
show("Android: emulatori e config (~/.android)", home.appendingPathComponent(".android"))
show("Android SDK", home.appendingPathComponent("Library/Android/sdk"))
show("Docker (disco virtuale)", home.appendingPathComponent("Library/Containers/com.docker.docker/Data/vms/0/data/Docker.raw"))
if let out = Shell.run("brew", ["list", "--versions"], environment: ["HOMEBREW_NO_AUTO_UPDATE": "1", "HOMEBREW_NO_ANALYTICS": "1"]) {
    let multi = out.stdout.split(separator: "\n").filter { $0.split(separator: " ").count > 2 }.count
    row("Homebrew: formule con più versioni installate", "\(multi)")
}

// =============================================================================
title("2. Progetti in \(Paths.short(projDir.path)) non modificati da più di \(days) giorni")
note("node_modules, ios/Pods, ios|android/build, .expo, .next — ricreabili con install/build")
let projects = try await DormantProjectsCategory(roots: [projDir]).scan(settings: settings)
let projItems = projects.items
if !FileManager.default.fileExists(atPath: projDir.path) {
    note("Cartella \(Paths.short(projDir.path)) non trovata.")
} else if !projItems.isEmpty {
    print("        Peso  Fermo da  Cartella")
    printSorted(projItems.map { Line(kb: kb($0.sizeBytes), col: "\($0.ageDays(now: now) ?? 0)", text: $0.detail) }, " gg", 40)
    row("TOTALE (\(projItems.count) cartelle)", human(projItems.reduce(0) { $0 + kb($1.sizeBytes) }))
} else {
    note("Nessuna cartella trovata oltre la soglia.")
}
note("Con pnpm lo spazio reale liberato è minore (i file sono collegati allo store).")

// =============================================================================
title("3. Xcode — quello che SimCleaner non copre")
note("Non analizzato da Lustro: Xcode (DerivedData, runtime, Archives…) lo gestisce SimCleaner.")

// =============================================================================
title("4. Da valutare a mano (solo elenco)")

print("\n  4a. File oltre 1 GB non aperti da più di \(bigDays) giorni")
note("Esclusa ~/Library. Spotlight non indicizza tutte le cartelle.")
printSorted(ForgottenFilesCategory.bigFiles(days: bigDays, now: now).map {
    Line(kb: $0.logicalBytes / 1024, col: "\(Int(now.timeIntervalSince($0.lastUsed)) / 86400)", text: Paths.short($0.url.path))
}, " gg", 25)

print("\n  4b. Download più vecchi di \(dlDays) giorni")
if let old = ForgottenFilesCategory.oldDownloads(days: dlDays, now: now) {
    let lines = old.map { Line(kb: SizeCalculator.kilobytes($0.url) ?? 0, col: "\(Int(now.timeIntervalSince($0.modified)) / 86400)", text: $0.url.lastPathComponent) }
    row("\(lines.count) elementi", human(lines.reduce(0) { $0 + $1.kb }))
    if !lines.isEmpty { note("I 15 più pesanti:"); printSorted(lines, " gg", 15) }
} else {
    note("non leggibile")
}

print("\n  4c. Backup di iPhone/iPad sul Mac")
if let backups = ForgottenFilesCategory.deviceBackups() {
    for b in backups {
        let date = b.lastBackup.map { ISO8601DateFormatter().string(from: $0).prefix(10) } ?? ""
        row("\(b.deviceName) — ultimo backup \(date)", human(SizeCalculator.kilobytes(b.url) ?? 0))
    }
    if backups.isEmpty { note("Nessun backup.") }
} else {
    note("non leggibile (serve Accesso completo al disco per il Terminale)")
}

print("\n  4d. LaunchAgents/LaunchDaemons che puntano a programmi inesistenti")
let orphans = LeftoversCategory.orphanServices()
for o in orphans {
    print("  \(Paths.short(o.plist.path))")
    print("     → manca \(o.missingProgram)")
}
if orphans.isEmpty { note("Nessun residuo trovato.") }
note("Elenco completo: Impostazioni → Generali → Elementi login ed estensioni.")

print("\n  4e. Container di app che sembrano non esistere più")
note("Possibili residui: verifica prima, alcune estensioni non vengono trovate da Spotlight.")
if let containers = LeftoversCategory.orphanContainers() {
    let lines = containers.compactMap { c -> Line? in
        guard let k = SizeCalculator.kilobytes(c.url), k >= 1024 else { return nil }
        return Line(kb: k, col: "", text: c.id)
    }
    if lines.isEmpty { note("Nessuno sopra 1 MB.") } else { printSorted(lines, "", 25) }
} else {
    note("non leggibile (serve Accesso completo al disco per il Terminale)")
}

func topFolders(_ dir: URL, _ n: Int) {
    let lines = (try? FileManager.default.contentsOfDirectory(atPath: dir.path))?.filter { !$0.hasPrefix(".") }.compactMap { name -> Line? in
        let url = dir.appendingPathComponent(name)
        var d: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &d), d.boolValue,
              let k = SizeCalculator.kilobytes(url) else { return nil }
        return Line(kb: k, col: "", text: name)
    } ?? []
    printSorted(lines, "", n)
}
print("\n  4f. Le 20 cartelle più pesanti in Application Support")
note("Da confrontare con le app che hai: quelle di app disinstallate sono residui.")
topFolders(home.appendingPathComponent("Library/Application Support"), 20)

print("\n  4g. Le 10 cache più pesanti (~/Library/Caches)")
topFolders(home.appendingPathComponent("Library/Caches"), 10)

print("\n  4h. Altro")
total = 0
show("Cestino", home.appendingPathComponent(".Trash"))
let tm = TimeMachineStatus.read()
row("Snapshot locali di Time Machine", "\(tm.snapshots.count)")
note("(macOS li elimina da solo quando serve spazio)")

print(); note("Fine analisi. Nessun file è stato modificato.")

// =============================================================================
// Riepilogo come lo mostra l'app (categorie della SPEC, §4).
let report = await Scanner.scanAll(settings: settings)
print("\n== Lustro: riepilogo per categoria ==")
for c in report.categories {
    row("\(c.title) — \(c.summary)", ByteFormat.string(c.displayBytes))
    for g in c.groups where c.groups.count > 1 && (g.totalBytes > 0 || !g.items.isEmpty) {
        row("   \(g.title)", ByteFormat.string(g.totalBytes))
    }
    for n in c.notes { note("   · \(n)") }
}
row("Recuperabile", ByteFormat.string(report.recoverableBytes))
if let last = report.timeMachine.latestBackup {
    row("Ultimo backup di Time Machine", last.formatted(date: .abbreviated, time: .shortened))
} else {
    row("Ultimo backup di Time Machine", "sconosciuto")
}
