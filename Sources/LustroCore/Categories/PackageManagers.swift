import Foundation

/// 2 · Cache dei package manager — `regenerable`, si puliscono solo con i comandi ufficiali.
public struct PackageManagersCategory: CleanupCategory {
    public let id = "packageManagers"
    public let title = "Package manager"
    public static let threshold: Int64 = 5 * GB.one

    public init() {}

    public struct Tool: Sendable {
        public let name: String
        public let executable: String?        // nil: non serve un eseguibile (es. SPM)
        public let paths: [URL]
        public let action: CleanupAction
        /// App che usa la cache: se è aperta la voce si salta.
        public var requiresClosedApp: String? = nil
    }

    public static var tools: [Tool] {
        let h = Paths.home
        return [
            Tool(name: "Homebrew", executable: "brew",
                 paths: [h.appendingPathComponent("Library/Caches/Homebrew")],
                 action: .officialCommand(["brew", "cleanup", "--prune=all"])),
            Tool(name: "npm", executable: "npm",
                 paths: [h.appendingPathComponent(".npm")],
                 action: .officialCommand(["npm", "cache", "clean", "--force"])),
            Tool(name: "Yarn", executable: "yarn",
                 paths: [h.appendingPathComponent("Library/Caches/Yarn"), h.appendingPathComponent(".yarn/berry/cache")],
                 action: .officialCommand(["yarn", "cache", "clean"])),
            Tool(name: "pnpm", executable: "pnpm",
                 paths: [h.appendingPathComponent("Library/pnpm/store")],
                 action: .officialCommand(["pnpm", "store", "prune"])),
            Tool(name: "Bun", executable: "bun",
                 paths: [h.appendingPathComponent(".bun/install/cache")],
                 action: .officialCommand(["bun", "pm", "cache", "rm"])),
            Tool(name: "CocoaPods", executable: "pod",
                 paths: [h.appendingPathComponent("Library/Caches/CocoaPods")],
                 action: .officialCommand(["pod", "cache", "clean", "--all"])),
            // Solo la cache. ~/Library/org.swift.swiftpm non si tocca: contiene la configurazione (collections.json)
            // e le impronte di sicurezza dei pacchetti, non cose che si riscaricano.
            Tool(name: "Swift PM", executable: nil,
                 paths: [h.appendingPathComponent("Library/Caches/org.swift.swiftpm")],
                 action: .emptyFolderContents, requiresClosedApp: "com.apple.dt.Xcode"),
        ]
    }

    public var allowedRoots: [URL] { Self.tools.flatMap(\.paths) }

    public static var cachesFolder: URL { Paths.inHome("Library/Caches") }

    /// Regola fissa della categoria: si tocca qualcosa solo se lo fa il comando ufficiale dello strumento,
    /// che sa cosa togliere, oppure se sta dentro ~/Library/Caches, la cartella che macOS riserva a ciò che si ricrea.
    /// Tutto il resto (configurazioni, impronte di sicurezza…) resta fuori.
    public static func isAllowed(action: CleanupAction, url: URL) -> Bool {
        if case .officialCommand = action { return true }
        return PathPolicy.isInside(PathPolicy.normalize(url), PathPolicy.normalize(cachesFolder) + "/")
            && PathPolicy.normalize(url) != PathPolicy.normalize(cachesFolder)
    }

    public func scan(settings: ScanSettings) async throws -> CategoryResult {
        var items: [CleanupItem] = []
        var notes: [String] = []
        for tool in Self.tools {
            let existing = tool.paths.filter { exists($0.path) && Self.isAllowed(action: tool.action, url: $0) }
            // Se il tool non è installato la riga non compare (le cache di SPM non hanno un comando).
            if let exe = tool.executable, Shell.which(exe) == nil {
                if !existing.isEmpty { notes.append("\(tool.name): cache presente ma comando `\(exe)` non trovato.") }
                continue
            }
            let sizes = await SizeCalculator.allocatedBytes(existing)
            for (url, size) in zip(existing, sizes) {
                guard let size else {
                    notes.append("\(tool.name): \(Paths.short(url.path)) non leggibile.")
                    continue
                }
                items.append(CleanupItem(
                    categoryID: id,
                    title: existing.count > 1 ? "\(tool.name) · \(url.lastPathComponent)" : tool.name,
                    url: url,
                    kind: tool.name,
                    sizeBytes: size,
                    safety: .regenerable,
                    action: tool.action,
                    requiresClosedApp: tool.requiresClosedApp,
                    preselected: true,
                    note: tool.requiresClosedApp != nil ? "solo con Xcode chiuso" : nil
                ))
            }
        }
        let names = items.filter { $0.sizeBytes > 1024 * 1024 }.map(\.kind)
        let summary = names.isEmpty ? "Cache vuote" : NSOrderedSet(array: names).array.map { "\($0)" }.joined(separator: ", ")
        return CategoryResult(id: id, title: title, summary: summary,
                              groups: [ItemGroup(id: id, title: title, items: items)],
                              notes: notes, threshold: settings.threshold(id, default: Self.threshold))
    }
}
