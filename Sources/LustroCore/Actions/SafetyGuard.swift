import Foundation

/// Decide se una voce si può toccare, in base alle regole fisse del §1 e del §5.2.
public struct SafetyGuard: Sendable {
    public let policy: PathPolicy
    public let roots: [URL]

    public init(policy: PathPolicy, roots: [URL]) {
        self.policy = policy
        self.roots = roots
    }

    /// `nil` se si può procedere, altrimenti il motivo per cui no.
    public func refusal(for url: URL) -> String? {
        if policy.isBlacklisted(url) { return "percorso protetto" }
        if policy.isExcluded(url) { return "cartella esclusa nelle Impostazioni" }
        if !policy.allows(url, roots: roots) { return "fuori dalle cartelle della categoria" }
        // Un link non si sposta mai al posto della sua destinazione, e la radice dev'essere il percorso reale.
        if FileStat.lstat(url.path)?.isSymlink == true { return "è un link simbolico" }
        return nil
    }
}

/// Ricontrollo subito prima di agire (§5.3). Se qualcosa non torna, la voce si salta senza chiedere.
public struct Revalidator: Sendable {
    public let guardian: SafetyGuard
    public let settings: ScanSettings
    public let isAppRunning: @Sendable (String) -> Bool
    public let now: Date

    public init(guardian: SafetyGuard, settings: ScanSettings, isAppRunning: @escaping @Sendable (String) -> Bool, now: Date = Date()) {
        self.guardian = guardian
        self.settings = settings
        self.isAppRunning = isAppRunning
        self.now = now
    }

    /// Tolleranza sulla dimensione: ±10%, ma almeno 1 MB, perché le cartelle piccole cambiano di qualche KB da sole.
    static func sizeMatches(_ expected: Int64, _ actual: Int64) -> Bool {
        abs(actual - expected) <= max(expected / 10, 1024 * 1024)
    }

    /// `nil` se la voce è ancora quella dell'analisi, altrimenti il motivo del salto.
    /// Restituisce anche la dimensione misurata ora, che è quella da registrare.
    public func check(_ item: CleanupItem) -> (reason: String?, currentBytes: Int64) {
        guard let url = item.url else { return ("nessun percorso", 0) }

        // 1. Esiste ancora e rispetta ancora la politica dei percorsi.
        guard let st = FileStat.lstat(url.path) else { return ("non esiste più", 0) }
        if let refusal = guardian.refusal(for: url) { return (refusal, 0) }

        // 2. È la stessa cartella dell'analisi. La data si confronta solo per ciò che si sposta intero:
        //    le cartelle di cache cambiano data quando l'app scrive, ed è innocuo.
        if let inode = item.fingerprint.inode, inode != st.inode { return ("sostituita dopo l'analisi", 0) }
        if item.action == .moveToTrash, let date = item.fingerprint.modificationDate,
           abs(date.timeIntervalSince(st.modificationDate)) > 1 {
            return ("modificata dopo l'analisi", 0)
        }

        // 3. La regola d'età vale ancora: il progetto non è stato toccato nel frattempo.
        if item.categoryID == "dormantProjects" {
            guard let found = ProjectScanner.classify(url),
                  Int(now.timeIntervalSince(found.lastActivity)) / 86400 >= settings.dormantDays
            else { return ("il progetto è stato usato di recente", 0) }
        }

        // 3b. Un servizio è ancora orfano: il programma a cui punta manca ancora.
        if case .unloadAndTrash = item.action {
            let plist = Plist.read(url)
            let program = plist?["Program"] as? String ?? (plist?["ProgramArguments"] as? [Any])?.first as? String
            guard let program, program.hasPrefix("/"), !FileManager.default.fileExists(atPath: program) else {
                return ("il programma del servizio esiste di nuovo", 0)
            }
        }

        // 3c. Package manager: solo comandi ufficiali o cartelle dentro ~/Library/Caches.
        if item.categoryID == "packageManagers" && !PackageManagersCategory.isAllowed(action: item.action, url: url) {
            return ("né comando ufficiale né dentro ~/Library/Caches", 0)
        }

        // 4. L'app collegata è ancora chiusa.
        if let bundleID = item.requiresClosedApp, isAppRunning(bundleID) { return ("l'app è aperta", 0) }

        // 5. La dimensione è vicina a quella analizzata. Per i comandi ufficiali non serve: decidono loro.
        let current = SizeCalculator.allocatedBytes(url) ?? 0
        if case .officialCommand = item.action { return (nil, current) }
        if !Self.sizeMatches(item.sizeBytes, current) { return ("la dimensione è cambiata dall'analisi", current) }
        return (nil, current)
    }
}
