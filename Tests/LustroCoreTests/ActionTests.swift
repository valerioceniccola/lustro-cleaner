import Foundation
import Testing
@testable import LustroCore

/// File system finto: registra cosa verrebbe spostato o eseguito, senza toccare nulla.
final class FakeOps: FileOperations, @unchecked Sendable {
    private let lock = NSLock()
    private(set) var trashed: [URL] = []
    private(set) var commands: [(URL, [String])] = []
    var commandStatus: Int32 = 0
    var failTrash = false

    func trash(_ url: URL) throws -> URL? {
        lock.lock(); defer { lock.unlock() }
        if failTrash { throw CocoaError(.fileWriteNoPermission) }
        trashed.append(url)
        return URL(fileURLWithPath: "/fake/.Trash").appendingPathComponent(url.lastPathComponent)
    }

    func run(_ executable: URL, _ args: [String], environment: [String: String], currentDirectory: URL) -> Shell.Output? {
        lock.lock(); defer { lock.unlock() }
        commands.append((executable, args))
        return Shell.Output(status: commandStatus, stdout: "fatto", stderr: "")
    }

    private(set) var removed: [URL] = []
    private(set) var unlocked: [URL] = []
    /// Elementi «bloccati»: si eliminano solo dopo `unlock`.
    var locked: Set<URL> = []

    func remove(_ url: URL) throws {
        lock.lock(); defer { lock.unlock() }
        if locked.contains(url) { throw CocoaError(.fileWriteNoPermission) }
        removed.append(url)
    }

    func unlock(_ url: URL) {
        lock.lock(); defer { lock.unlock() }
        unlocked.append(url)
        locked.remove(url)
    }
}

/// Prepara voce ed esecutore su una cartella finta, con la stessa logica dell'app.
struct ActionFixture {
    let sandbox: Sandbox
    let ops = FakeOps()

    init() throws { sandbox = try Sandbox() }

    func item(_ url: URL, category: String = "appCaches", safety: SafetyLevel = .regenerable,
              action: CleanupAction = .moveToTrash, app: String? = nil, size: Int64? = nil) -> CleanupItem {
        CleanupItem(categoryID: category, title: url.lastPathComponent, url: url, kind: "k",
                    sizeBytes: size ?? SizeCalculator.allocatedBytes(url) ?? 0, safety: safety, action: action,
                    requiresClosedApp: app)
    }

    func runner(dryRun: Bool = false, roots: [URL]? = nil, running: Set<String> = [], excluded: [URL] = []) -> ActionRunner {
        let guardian = SafetyGuard(policy: PathPolicy(excluded: excluded), roots: roots ?? [sandbox.root])
        let settings = ScanSettings(projectRoots: [sandbox.root], excludedPaths: excluded)
        return ActionRunner(revalidator: Revalidator(guardian: guardian, settings: settings, isAppRunning: { running.contains($0) }),
                            ops: ops, dryRun: dryRun)
    }
}

@Suite struct ActionRunnerTests {
    @Test func movesRegenerableItemToTrash() throws {
        let f = try ActionFixture()
        let dir = try f.sandbox.dir("cache/thing")
        try f.sandbox.file("cache/thing/a.bin", bytes: 50_000)
        let e = f.runner().execute(f.item(dir))
        #expect(e.result == "ok")
        #expect(f.ops.trashed == [dir])
        #expect(e.trashURL != nil)
        #expect(!e.dryRun)
    }

    @Test func dryRunChecksButTouchesNothing() throws {
        let f = try ActionFixture()
        let dir = try f.sandbox.dir("x")
        let e = f.runner(dryRun: true).execute(f.item(dir))
        #expect(e.result == "ok")
        #expect(e.dryRun)
        #expect(f.ops.trashed.isEmpty)
        #expect(f.ops.commands.isEmpty)
    }

    @Test func nonRegenerableIsNeverTouchedForReal() throws {
        let f = try ActionFixture()
        let dir = try f.sandbox.dir("leftover")
        for safety in [SafetyLevel.probablyUnused, .userOwned] {
            let e = f.runner().execute(f.item(dir, safety: safety))
            #expect(e.result.hasPrefix("saltata"))
        }
        #expect(f.ops.trashed.isEmpty)
    }

    @Test func refusesOutsideRootsAndExcluded() throws {
        let f = try ActionFixture()
        let inside = try f.sandbox.dir("allowed/a")
        let outside = try f.sandbox.dir("other/b")
        let r = f.runner(roots: [f.sandbox.root.appendingPathComponent("allowed")])
        #expect(r.execute(f.item(outside)).result == "saltata: fuori dalle cartelle della categoria")
        let excluded = f.runner(excluded: [inside])
        #expect(excluded.execute(f.item(inside)).result == "saltata: cartella esclusa nelle Impostazioni")
        #expect(f.ops.trashed.isEmpty)
    }

    @Test func refusesSymlinkRoot() throws {
        let f = try ActionFixture()
        let real = try f.sandbox.dir("real")
        let link = f.sandbox.root.appendingPathComponent("link")
        try f.sandbox.fm.createSymbolicLink(at: link, withDestinationURL: real)
        let e = f.runner().execute(f.item(link))
        #expect(e.result.hasPrefix("saltata"))
        #expect(f.ops.trashed.isEmpty)
    }

    @Test func skipsWhenItemChangedAfterScan() throws {
        let f = try ActionFixture()
        let dir = try f.sandbox.dir("p/node_modules")
        let item = f.item(dir)
        // Sostituita: stesso nome, cartella nuova.
        try f.sandbox.fm.removeItem(at: dir)
        try f.sandbox.dir("p/node_modules")
        #expect(f.runner().execute(item).result == "saltata: sostituita dopo l'analisi")

        // Cresciuta molto: oltre ±10% e oltre 1 MB.
        let grown = try f.sandbox.dir("g")
        let small = f.item(grown)
        try f.sandbox.file("g/big.bin", bytes: 5_000_000)
        try f.sandbox.fm.setAttributes([.modificationDate: small.fingerprint.modificationDate!], ofItemAtPath: grown.path)
        #expect(f.runner().execute(small).result == "saltata: la dimensione è cambiata dall'analisi")

        // Sparita.
        let gone = try f.sandbox.dir("gone")
        let goneItem = f.item(gone)
        try f.sandbox.fm.removeItem(at: gone)
        #expect(f.runner().execute(goneItem).result == "saltata: non esiste più")
        #expect(f.ops.trashed.isEmpty)
    }

    @Test func skipsWhenAppIsOpen() throws {
        let f = try ActionFixture()
        let dir = try f.sandbox.dir("Caches/com.spotify.client")
        let e = f.runner(running: ["com.spotify.client"]).execute(f.item(dir, action: .emptyFolderContents, app: "com.spotify.client"))
        #expect(e.result == "saltata: l'app è aperta")
        #expect(f.ops.trashed.isEmpty)
    }

    @Test func skipsProjectTouchedSinceScan() throws {
        let f = try ActionFixture()
        try f.sandbox.dir("proj/node_modules", mtime: daysAgo(400))
        try f.sandbox.dir("proj", mtime: daysAgo(400))
        let item = f.item(f.sandbox.root.appendingPathComponent("proj/node_modules"), category: "dormantProjects")
        try f.sandbox.file("proj/package.json")   // il progetto è stato toccato oggi
        let e = f.runner().execute(item)
        #expect(e.result == "saltata: il progetto è stato usato di recente")
    }

    @Test func emptiesContentsButKeepsFolder() throws {
        let f = try ActionFixture()
        let cache = try f.sandbox.dir("Caches/app")
        try f.sandbox.file("Caches/app/one.bin", bytes: 10_000)
        try f.sandbox.file("Caches/app/.hidden", bytes: 10)
        try f.sandbox.dir("Caches/app/sub")
        let e = f.runner().execute(f.item(cache, action: .emptyFolderContents))
        #expect(e.result == "ok")
        #expect(Set(f.ops.trashed.map(\.lastPathComponent)) == [".hidden", "one.bin", "sub"])
        #expect(!f.ops.trashed.contains(cache))
    }

    @Test func emptyContentsNeverMovesLinkTargetsOutsideRoots() throws {
        let f = try ActionFixture()
        let outside = try Sandbox()
        try outside.file("precious/data.bin")
        let cache = try f.sandbox.dir("Caches/app")
        try f.sandbox.fm.createSymbolicLink(at: cache.appendingPathComponent("link"),
                                            withDestinationURL: outside.root.appendingPathComponent("precious"))
        let e = f.runner().execute(f.item(cache, action: .emptyFolderContents))
        #expect(f.ops.trashed.isEmpty)
        #expect(e.output?.contains("link") == true)
    }

    @Test func runsOfficialCommandWithResolvedExecutable() throws {
        let f = try ActionFixture()
        let cache = try f.sandbox.dir(".npm")
        let e = f.runner().execute(f.item(cache, action: .officialCommand(["ls", "-la"])))
        #expect(e.result == "ok")
        #expect(f.ops.commands.count == 1)
        #expect(f.ops.commands[0].0.path.hasSuffix("/ls"))
        #expect(f.ops.commands[0].1 == ["-la"])
        #expect(e.command == "ls -la")
        #expect(f.ops.trashed.isEmpty)
    }

    @Test func commandFailuresAreReported() throws {
        let f = try ActionFixture()
        let cache = try f.sandbox.dir(".npm")
        #expect(f.runner().execute(f.item(cache, action: .officialCommand(["comando-che-non-esiste"]))).result
                == "errore: comando comando-che-non-esiste non trovato")
        f.ops.commandStatus = 1
        #expect(f.runner().execute(f.item(cache, action: .officialCommand(["ls"]))).result.hasPrefix("errore: ls è uscito"))
    }

    @Test func trashErrorsAreReported() throws {
        let f = try ActionFixture()
        let dir = try f.sandbox.dir("x")
        f.ops.failTrash = true
        #expect(f.runner().execute(f.item(dir)).result.hasPrefix("errore"))
    }

    @Test func reportOnlyAndUnsupportedActionsAreSkipped() throws {
        let f = try ActionFixture()
        let dir = try f.sandbox.dir("x")
        #expect(f.runner().execute(f.item(dir, action: .reportOnly)).result.hasPrefix("saltata"))
        #expect(f.runner().execute(f.item(dir, action: .unloadAndTrash(plist: dir))).result.hasPrefix("saltata"))
        #expect(f.ops.trashed.isEmpty)
    }

    @Test func sizeTolerance() {
        #expect(Revalidator.sizeMatches(100 * 1024 * 1024, 109 * 1024 * 1024))
        #expect(!Revalidator.sizeMatches(100 * 1024 * 1024, 120 * 1024 * 1024))
        #expect(Revalidator.sizeMatches(8 * 1024, 900 * 1024))   // sotto 1 MB di differenza
    }
}

@Suite struct TrashEmptierTests {
    func make(_ f: ActionFixture, open: [String: Set<String>] = [:]) throws -> (TrashEmptier, URL) {
        let trash = try f.sandbox.dir(".Trash")
        let emptier = TrashEmptier(trashFolders: [trash], ops: f.ops, openFiles: { _ in open })
        return (emptier, trash)
    }

    @Test func listsEverythingInTheTrashWithSizes() throws {
        let f = try ActionFixture()
        let (emptier, _) = try make(f)
        try f.sandbox.file(".Trash/a.bin", bytes: 40_000)
        try f.sandbox.file(".Trash/folder/b.bin", bytes: 10_000)
        try f.sandbox.file(".Trash/.DS_Store")
        let items = emptier.contents()
        #expect(items.map(\.url.lastPathComponent) == ["a.bin", "folder"])
        #expect(items.allSatisfy { $0.bytes > 0 })
    }

    @Test func emptiesEverythingButSkipsItemsInUseUnlessForced() throws {
        let f = try ActionFixture()
        let trashPath = f.sandbox.root.appendingPathComponent(".Trash").path
        let (emptier, _) = try make(f, open: [trashPath + "/busy/log.txt": ["Spotify"]])
        try f.sandbox.file(".Trash/free.bin")
        try f.sandbox.file(".Trash/busy/log.txt")
        let items = emptier.contents()
        #expect(items.first { $0.url.lastPathComponent == "busy" }?.usedBy == ["Spotify"])

        let normal = emptier.empty(items, forceInUse: false, dryRun: false)
        #expect(f.ops.removed.map(\.lastPathComponent) == ["free.bin"])
        #expect(normal.first { $0.item.hasSuffix("busy") }?.result == "saltata: in uso da Spotify")

        _ = emptier.empty(items.filter(\.isInUse), forceInUse: true, dryRun: false)
        #expect(f.ops.removed.map(\.lastPathComponent) == ["free.bin", "busy"])
    }

    @Test func lockedItemsAreUnlockedOnlyWhenForced() throws {
        let f = try ActionFixture()
        let (emptier, trash) = try make(f)
        try f.sandbox.file(".Trash/locked.bin")
        let url = trash.appendingPathComponent("locked.bin")
        f.ops.locked = [url]
        let items = emptier.contents()
        #expect(emptier.empty(items, forceInUse: false, dryRun: false)[0].result.hasPrefix("errore"))
        #expect(f.ops.unlocked.isEmpty)
        #expect(emptier.empty(items, forceInUse: true, dryRun: false)[0].result == "ok")
        #expect(f.ops.unlocked == [url])
    }

    @Test func dryRunDeletesNothing() throws {
        let f = try ActionFixture()
        let (emptier, _) = try make(f)
        try f.sandbox.file(".Trash/a.bin")
        let entries = emptier.empty(emptier.contents(), forceInUse: true, dryRun: true)
        #expect(entries.map(\.result) == ["ok"])
        #expect(entries.allSatisfy { $0.dryRun && $0.action == "emptyTrash" })
        #expect(f.ops.removed.isEmpty)
    }

    @Test func neverDeletesOutsideTheTrash() throws {
        let f = try ActionFixture()
        let (emptier, _) = try make(f)
        let precious = try f.sandbox.file("Documents/precious.txt")
        let fake = TrashEmptier.Item(url: precious, bytes: 1, usedBy: [])
        let nested = try f.sandbox.file(".Trash/folder/inner.txt")
        let inner = TrashEmptier.Item(url: nested, bytes: 1, usedBy: [])
        let results = emptier.empty([fake, inner], forceInUse: true, dryRun: false)
        #expect(results.allSatisfy { $0.result == "saltata: non è nel Cestino" })
        #expect(f.ops.removed.isEmpty)
    }
}
