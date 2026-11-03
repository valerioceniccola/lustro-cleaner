import Foundation

/// Esegue l'azione di una voce dopo averla ricontrollata, e restituisce la riga per il registro.
///
/// Regole fisse (§1):
/// - le voci non `regenerable` (residui, file tuoi) si toccano solo con un backup di Time Machine recente (§1.7);
/// - niente si elimina direttamente: si sposta nel Cestino, oppure si lancia il comando ufficiale;
/// - in modalità prova si fanno tutti i controlli ma nessuna operazione sul disco.
public struct ActionRunner: Sendable {
    public let revalidator: Revalidator
    public let ops: any FileOperations
    public let dryRun: Bool
    /// C'è un backup recente: si possono toccare anche le voci che non si ricreano.
    public let backupAllowsNonRegenerable: Bool

    public init(revalidator: Revalidator, ops: any FileOperations = SystemFileOperations(), dryRun: Bool,
                backupAllowsNonRegenerable: Bool = false) {
        self.revalidator = revalidator
        self.ops = ops
        self.dryRun = dryRun
        self.backupAllowsNonRegenerable = backupAllowsNonRegenerable
    }

    /// Prepara un esecutore per una categoria, con le sue radici consentite e le impostazioni correnti.
    public static func forCategory(_ categoryID: String, settings: ScanSettings, dryRun: Bool, backupOK: Bool = false,
                                   isAppRunning: @escaping @Sendable (String) -> Bool,
                                   ops: any FileOperations = SystemFileOperations()) -> ActionRunner {
        let roots = Scanner.categories(settings: settings).first { $0.id == categoryID }?.allowedRoots ?? []
        let guardian = SafetyGuard(policy: PathPolicy(excluded: settings.excludedPaths), roots: roots)
        return ActionRunner(revalidator: Revalidator(guardian: guardian, settings: settings, isAppRunning: isAppRunning),
                            ops: ops, dryRun: dryRun, backupAllowsNonRegenerable: backupOK)
    }

    public func execute(_ item: CleanupItem) -> LogEntry {
        func entry(_ result: String, bytes: Int64 = 0, trashURL: URL? = nil, output: String? = nil) -> LogEntry {
            LogEntry(category: item.categoryID, item: item.url?.path ?? item.detail, action: item.action.logName,
                     bytes: bytes, result: result, trashURL: trashURL?.path, command: item.action.commandLine,
                     output: output, dryRun: dryRun)
        }

        if !dryRun && item.safety != .regenerable && !backupAllowsNonRegenerable {
            return entry("saltata: serve un backup di Time Machine recente")
        }
        switch item.action {
        case .reportOnly, .openSettings:
            return entry("saltata: azione non disponibile in questa versione")
        default: break
        }

        let (reason, current) = revalidator.check(item)
        if let reason { return entry("saltata: \(reason)") }
        if dryRun { return entry("ok", bytes: current) }

        switch item.action {
        case .moveToTrash:
            guard let url = item.url else { return entry("saltata: nessun percorso") }
            do {
                let dest = try ops.trash(url)
                return entry("ok", bytes: current, trashURL: dest)
            } catch {
                return entry("errore: \(error.localizedDescription)")
            }

        case .emptyFolderContents:
            guard let url = item.url else { return entry("saltata: nessun percorso") }
            return emptyContents(of: url, entry: entry)

        case .officialCommand(let args):
            return runCommand(args, item: item, before: current, entry: entry)

        case .unloadAndTrash(let plist):
            do {
                // In /Library servono i permessi di amministratore; i LaunchAgent dell'utente no.
                if plist.path.hasPrefix("/Library/") {
                    return entry("ok", bytes: current, trashURL: try ops.adminUnloadAndTrash(plist))
                }
                ops.bootoutUserAgent(plist)
                return entry("ok", bytes: current, trashURL: try ops.trash(plist))
            } catch {
                return entry("errore: \(error.localizedDescription)")
            }

        default:
            return entry("saltata: azione non disponibile in questa versione")
        }
    }

    /// Sposta nel Cestino ciò che c'è dentro la cartella, che resta al suo posto (le app se la aspettano).
    private func emptyContents(of folder: URL, entry: (String, Int64, URL?, String?) -> LogEntry) -> LogEntry {
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: folder.path) else {
            return entry("errore: cartella non leggibile", 0, nil, nil)
        }
        var freed: Int64 = 0
        var failures: [String] = []
        for name in names.sorted() {
            let child = folder.appendingPathComponent(name)
            // Ogni elemento passa di nuovo dalla politica dei percorsi.
            if let refusal = revalidator.guardian.refusal(for: child), refusal != "è un link simbolico" {
                failures.append("\(name): \(refusal)")
                continue
            }
            let size = SizeCalculator.allocatedBytes(child) ?? 0
            do {
                _ = try ops.trash(child)   // un link si sposta come link, mai la sua destinazione
                freed += size
            } catch {
                failures.append("\(name): \(error.localizedDescription)")
            }
        }
        let result = failures.isEmpty ? "ok" : (freed > 0 ? "ok" : "errore: niente spostato")
        let note = failures.isEmpty ? nil : "Non spostati: " + failures.prefix(10).joined(separator: "; ")
        return entry(result, freed, nil, note)
    }

    /// Lancia il comando ufficiale con il percorso dell'eseguibile risolto e verificato.
    private func runCommand(_ args: [String], item: CleanupItem, before: Int64,
                            entry: (String, Int64, URL?, String?) -> LogEntry) -> LogEntry {
        guard let tool = args.first, let exe = Shell.which(tool),
              FileManager.default.isExecutableFile(atPath: exe.path) else {
            return entry("errore: comando \(args.first ?? "") non trovato", 0, nil, nil)
        }
        let env = ["HOMEBREW_NO_AUTO_UPDATE": "1", "HOMEBREW_NO_ANALYTICS": "1", "HOMEBREW_NO_ENV_HINTS": "1", "CI": "1"]
        guard let out = ops.run(exe, Array(args.dropFirst()), environment: env, currentDirectory: Paths.home) else {
            return entry("errore: impossibile avviare \(tool)", 0, nil, nil)
        }
        let text = (out.stdout + (out.stderr.isEmpty ? "" : "\n" + out.stderr)).trimmingCharacters(in: .whitespacesAndNewlines)
        let output = text.count > 2000 ? String(text.prefix(2000)) + "…" : text
        guard out.status == 0 else { return entry("errore: \(tool) è uscito con codice \(out.status)", 0, nil, output) }
        // Lo spazio liberato è quello che manca davvero dopo il comando.
        let after = item.url.flatMap { SizeCalculator.allocatedBytes($0) } ?? 0
        return entry("ok", max(0, before - after), nil, output.isEmpty ? nil : output)
    }
}
