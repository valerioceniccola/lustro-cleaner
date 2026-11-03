import Foundation

/// Il risultato di un'analisi completa, salvato in `~/Library/Application Support/Lustro/last-scan.json`.
public struct ScanReport: Codable, Sendable {
    /// Da aumentare quando cambiano le categorie o il formato: un'analisi salvata con un'altra versione
    /// viene scartata e rifatta, così l'app non mostra categorie che non esistono più.
    public static let currentVersion = 2

    public var version = ScanReport.currentVersion
    public let date: Date
    public var disk: DiskInfo?
    public var categories: [CategoryResult]
    public var timeMachine: TimeMachineStatus

    /// Totale recuperabile: solo voci pulibili, senza quelle `userOwned` o solo informative.
    public var recoverableBytes: Int64 {
        categories.flatMap(\.items)
            .filter { !$0.excludedFromTotal && $0.safety != .userOwned }
            .reduce(0) { $0 + $1.sizeBytes }
    }

    public func category(_ id: String) -> CategoryResult? { categories.first { $0.id == id } }

    /// Sostituisce il risultato di una categoria dopo un'analisi parziale.
    public mutating func replace(_ result: CategoryResult) {
        if let i = categories.firstIndex(where: { $0.id == result.id }) { categories[i] = result }
    }
}

public enum Scanner {
    /// Le categorie nell'ordine della pulizia guidata.
    public static func categories(settings: ScanSettings) -> [any CleanupCategory] {
        [
            DormantProjectsCategory(roots: settings.projectRoots),
            PackageManagersCategory(),
            AppCachesCategory(),
            LeftoversCategory(),
            ForgottenFilesCategory(),
            UnusedAppsCategory(),
        ]
    }

    /// Analizza tutte le categorie in parallelo. `progress` riceve ogni categoria appena completata,
    /// così l'interfaccia può aggiornarla senza aspettare le altre.
    public static func scanAll(settings: ScanSettings = ScanSettings(),
                               progress: (@Sendable (CategoryResult) -> Void)? = nil) async -> ScanReport {
        let cats = categories(settings: settings)
        async let tm = Task.detached { TimeMachineStatus.read() }.value
        let results = await withTaskGroup(of: (Int, CategoryResult).self) { group in
            for (i, cat) in cats.enumerated() {
                group.addTask {
                    let result: CategoryResult
                    do {
                        result = try await cat.scan(settings: settings)
                    } catch {
                        result = CategoryResult(id: cat.id, title: cat.title, summary: "Errore nell'analisi",
                                                groups: [], notes: [error.localizedDescription], threshold: nil)
                    }
                    progress?(result)
                    return (i, result)
                }
            }
            var out = [CategoryResult?](repeating: nil, count: cats.count)
            for await (i, r) in group { out[i] = r }
            return out.compactMap { $0 }
        }
        return ScanReport(date: Date(), disk: DiskInfo.root(), categories: results, timeMachine: await tm)
    }

    /// Analizza una sola categoria. `nil` se l'ID non esiste.
    public static func scan(categoryID: String, settings: ScanSettings = ScanSettings()) async -> CategoryResult? {
        guard let cat = categories(settings: settings).first(where: { $0.id == categoryID }) else { return nil }
        do {
            return try await cat.scan(settings: settings)
        } catch {
            return CategoryResult(id: cat.id, title: cat.title, summary: "Errore nell'analisi",
                                  groups: [], notes: [error.localizedDescription], threshold: nil)
        }
    }

    public static var storeURL: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Lustro/last-scan.json")
    }

    public static func save(_ report: ScanReport) throws {
        try FileManager.default.createDirectory(at: storeURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        let enc = JSONEncoder()
        enc.dateEncodingStrategy = .iso8601
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        try enc.encode(report).write(to: storeURL, options: .atomic)
    }

    public static func loadLast() -> ScanReport? {
        guard let data = try? Data(contentsOf: storeURL) else { return nil }
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .iso8601
        guard let report = try? dec.decode(ScanReport.self, from: data),
              report.version == ScanReport.currentVersion else { return nil }
        return report
    }
}
