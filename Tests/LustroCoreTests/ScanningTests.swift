import Foundation
import Testing
@testable import LustroCore

/// Struttura di cartelle finta in una directory temporanea, rimossa alla fine.
final class Sandbox {
    let root: URL
    let fm = FileManager.default

    init() throws {
        root = fm.temporaryDirectory.appendingPathComponent("lustro-tests-\(UUID().uuidString)")
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
    }

    deinit { try? fm.removeItem(at: root) }

    @discardableResult
    func dir(_ path: String, mtime: Date? = nil) throws -> URL {
        let url = root.appendingPathComponent(path)
        try fm.createDirectory(at: url, withIntermediateDirectories: true)
        if let mtime { try fm.setAttributes([.modificationDate: mtime], ofItemAtPath: url.path) }
        return url
    }

    @discardableResult
    func file(_ path: String, bytes: Int = 10, mtime: Date? = nil) throws -> URL {
        let url = root.appendingPathComponent(path)
        try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(repeating: 0x61, count: bytes).write(to: url)
        if let mtime { try fm.setAttributes([.modificationDate: mtime], ofItemAtPath: url.path) }
        return url
    }

    func duKB(_ url: URL) -> Int64 {
        let out = Shell.run(URL(fileURLWithPath: "/usr/bin/du"), ["-sk", url.path])!
        return Int64(out.stdout.split(separator: "\t").first!)!
    }
}

func daysAgo(_ d: Int) -> Date { Date().addingTimeInterval(TimeInterval(-d * 86400 - 3600)) }

@Suite struct SizeCalculatorTests {
    @Test func matchesDuOnPlainTree() throws {
        let s = try Sandbox()
        try s.file("a/one.bin", bytes: 100_000)
        try s.file("a/b/two.bin", bytes: 5_000)
        try s.file("a/b/c/three.bin", bytes: 1)
        #expect(SizeCalculator.kilobytes(s.root.appendingPathComponent("a")) == s.duKB(s.root.appendingPathComponent("a")))
    }

    @Test func countsHardlinksOnce() throws {
        let s = try Sandbox()
        let original = try s.file("t/original.bin", bytes: 200_000)
        try s.fm.linkItem(at: original, to: s.root.appendingPathComponent("t/link.bin"))
        let single = try Sandbox()
        try single.file("t/original.bin", bytes: 200_000)
        #expect(SizeCalculator.kilobytes(s.root.appendingPathComponent("t")) == SizeCalculator.kilobytes(single.root.appendingPathComponent("t")))
        #expect(SizeCalculator.kilobytes(s.root.appendingPathComponent("t")) == s.duKB(s.root.appendingPathComponent("t")))
    }

    @Test func doesNotFollowSymlinks() throws {
        let s = try Sandbox()
        try s.file("big/data.bin", bytes: 500_000)
        try s.dir("t")
        try s.fm.createSymbolicLink(at: s.root.appendingPathComponent("t/link"), withDestinationURL: s.root.appendingPathComponent("big"))
        let kb = try #require(SizeCalculator.kilobytes(s.root.appendingPathComponent("t")))
        #expect(kb < 100)
        #expect(kb == s.duKB(s.root.appendingPathComponent("t")))
    }

    @Test func missingPathIsNil() {
        #expect(SizeCalculator.allocatedBytes(URL(fileURLWithPath: "/nonexistent/lustro")) == nil)
    }

    @Test func unreadableRootIsNil() throws {
        let s = try Sandbox()
        let d = try s.dir("locked")
        try s.file("locked/x.bin")
        chmod(d.path, 0)
        defer { chmod(d.path, 0o755) }
        #expect(SizeCalculator.allocatedBytes(d) == nil)
    }

    @Test func scriptFormatting() {
        #expect(ByteFormat.script(kilobytes: 8) == "8 KB")
        #expect(ByteFormat.script(kilobytes: 1024) == "1 MB")
        #expect(ByteFormat.script(kilobytes: 788_480) == "770 MB")
        #expect(ByteFormat.script(kilobytes: 1_887_437) == "1.8 GB")
        #expect(ByteFormat.string(8 * 1_073_741_824) == "8,0 GB")
    }
}

@Suite struct ProjectScannerTests {
    @Test func findsTargetsAndPrunes() throws {
        let s = try Sandbox()
        try s.file("p1/node_modules/dep/node_modules/inner/index.js")   // annidata: non va trovata
        try s.dir("p2/.next")
        try s.dir("p3/ios/Pods")
        try s.dir("p3/android/build")
        try s.dir("p4/Pods")                       // Pods fuori da ios: fermata ma scartata
        try s.dir("p5/build/node_modules")         // dentro build: non raggiunta, come con -prune
        try s.dir("p6/.hidden/node_modules")       // cartella nascosta: saltata
        try s.dir("p7/Tool.app/node_modules")      // bundle: saltato
        try s.dir("p8/Foto.photoslibrary/node_modules")

        let targets = Set(ProjectScanner.targets(under: s.root).map { $0.path.replacingOccurrences(of: s.root.path + "/", with: "") })
        #expect(targets == ["p1/node_modules", "p2/.next", "p3/ios/Pods", "p3/android/build", "p4/Pods", "p5/build"])

        let found = Set(ProjectScanner.scan(root: s.root).map(\.kind))
        #expect(found == ["node_modules", ".next", "ios/Pods", "android/build"])
    }

    @Test func excludedFoldersAreSkipped() throws {
        let s = try Sandbox()
        try s.dir("keep/node_modules")
        try s.dir("skip/node_modules")
        let found = ProjectScanner.scan(root: s.root, excluded: [s.root.appendingPathComponent("skip")])
        #expect(found.map(\.project.lastPathComponent) == ["keep"])
    }

    @Test func ageIsMostRecentOfProjectFiles() throws {
        let s = try Sandbox()
        try s.dir("old/node_modules", mtime: daysAgo(400))
        try s.file("old/package.json", mtime: daysAgo(300))
        try s.file("old/.git/index", mtime: daysAgo(200))
        try s.dir("old/.git", mtime: daysAgo(400))
        try s.dir("old", mtime: daysAgo(500))
        let found = try #require(ProjectScanner.classify(s.root.appendingPathComponent("old/node_modules")))
        #expect(Int(Date().timeIntervalSince(found.lastActivity)) / 86400 == 200)
    }

    @Test func podsProjectUsesPodfileLock() throws {
        let s = try Sandbox()
        try s.dir("app/ios/Pods")
        try s.file("app/ios/Podfile.lock", mtime: daysAgo(10))
        try s.dir("app", mtime: daysAgo(100))
        let found = try #require(ProjectScanner.classify(s.root.appendingPathComponent("app/ios/Pods")))
        #expect(found.project.lastPathComponent == "app")
        #expect(Int(Date().timeIntervalSince(found.lastActivity)) / 86400 == 10)
    }

    @Test func dormantCategoryAppliesThresholds() async throws {
        let s = try Sandbox()
        try s.file("recent/node_modules/a.js", bytes: 4096)
        try s.dir("recent/node_modules", mtime: daysAgo(5))
        try s.dir("recent", mtime: daysAgo(5))
        try s.file("medium/node_modules/a.js", bytes: 4096)
        try s.dir("medium", mtime: daysAgo(90))
        try s.file("ancient/node_modules/a.js", bytes: 4096)
        try s.file("ancient/package-lock.json", mtime: daysAgo(400))
        try s.dir("ancient", mtime: daysAgo(400))
        try s.file("nolock/node_modules/a.js", bytes: 4096)
        try s.file("nolock/package.json", mtime: daysAgo(400))
        try s.dir("nolock", mtime: daysAgo(400))

        let settings = ScanSettings(projectRoots: [s.root])
        let result = try await DormantProjectsCategory(roots: [s.root]).scan(settings: settings)
        let byProject = Dictionary(uniqueKeysWithValues: result.items.map { ($0.title, $0) })
        #expect(Set(byProject.keys) == ["medium", "ancient", "nolock"])
        #expect(byProject["medium"]?.preselected == false)
        #expect(byProject["ancient"]?.preselected == true)
        // Senza lockfile: mai preselezionato, confidenza incerta.
        #expect(byProject["nolock"]?.preselected == false)
        #expect(byProject["nolock"]?.confidence == .uncertain)
        #expect(result.items.allSatisfy { $0.safety == .regenerable && $0.action == .moveToTrash })
    }
}

@Suite struct LockfileTests {
    @Test func findsLockfileInMonorepoParentButNotAboveRoot() throws {
        let s = try Sandbox()
        try s.file("pnpm-lock.yaml")                      // sopra la radice: non conta
        try s.dir("root/mono/packages/web/node_modules")
        try s.file("root/mono/pnpm-lock.yaml")
        try s.dir("root/solo/node_modules")
        let root = s.root.appendingPathComponent("root")
        let found = Dictionary(uniqueKeysWithValues: ProjectScanner.scan(root: root).map { ($0.project.lastPathComponent, $0) })
        #expect(found["web"]?.lockfile?.lastPathComponent == "pnpm-lock.yaml")
        #expect(found["solo"]?.lockfile == nil)
    }

    @Test func podsNeedPodfileLockBuildsNeedNothing() throws {
        let s = try Sandbox()
        try s.dir("a/ios/Pods")
        try s.file("a/ios/Podfile.lock")
        try s.dir("b/ios/Pods")
        try s.dir("c/android/build")
        let found = Dictionary(uniqueKeysWithValues: ProjectScanner.scan(root: s.root).map { ($0.project.lastPathComponent, $0) })
        #expect(found["a"]?.lockfile != nil)
        #expect(found["b"]?.lockfile == nil)
        #expect(found["c"]?.kind == "android/build")
    }
}

@Suite struct PathPolicyTests {
    let home = URL(fileURLWithPath: "/Users/test")

    @Test func allowsOnlyInsideRoots() {
        let p = PathPolicy(home: home)
        let roots = [URL(fileURLWithPath: "/Users/test/Developer")]
        #expect(p.allows(URL(fileURLWithPath: "/Users/test/Developer/a/node_modules"), roots: roots))
        #expect(p.allows(URL(fileURLWithPath: "/Users/test/Developer"), roots: roots))
        #expect(!p.allows(URL(fileURLWithPath: "/Users/test/Developer2/x"), roots: roots))
        #expect(!p.allows(URL(fileURLWithPath: "/Users/test/Developer/../Documents"), roots: roots))
    }

    @Test func userExclusionsWin() {
        let p = PathPolicy(home: home, excluded: [URL(fileURLWithPath: "/Users/test/Developer/keep")])
        let roots = [URL(fileURLWithPath: "/Users/test/Developer")]
        #expect(!p.allows(URL(fileURLWithPath: "/Users/test/Developer/keep/node_modules"), roots: roots))
        #expect(p.isExcluded(URL(fileURLWithPath: "/Users/test/Developer/keep")))
    }

    @Test func blacklist() {
        let p = PathPolicy(home: home)
        for path in ["/System/Library", "/usr/bin", "/Users/test", "/Users/test/Documents/a",
                     "/Users/test/Desktop", "/Users/test/Library/Mobile Documents/x", "/Users/test/Library/Mail",
                     "/Users/test/Pictures/Foto.photoslibrary/originals", "/", "/Library/Apple/x"] {
            #expect(p.isBlacklisted(URL(fileURLWithPath: path)), "\(path)")
        }
        for path in ["/Users/test/Developer/a/node_modules", "/Users/test/Library/Caches/com.spotify.client",
                     "/Users/test/DocumentsOld"] {
            #expect(!p.isBlacklisted(URL(fileURLWithPath: path)), "\(path)")
        }
    }

    @Test func resolvesSymlinksBeforeComparing() throws {
        let s = try Sandbox()
        let real = try s.dir("real/inside")
        let link = s.root.appendingPathComponent("link")
        try s.fm.createSymbolicLink(at: link, withDestinationURL: s.root.appendingPathComponent("real"))
        let p = PathPolicy(home: home)
        #expect(!p.allows(link.appendingPathComponent("inside"), roots: [s.root.appendingPathComponent("other")]))
        #expect(p.allows(link.appendingPathComponent("inside"), roots: [real.deletingLastPathComponent()]))
    }
}

@Suite struct ModelTests {
    @Test func onlyRegenerableCanBePreselected() {
        let a = CleanupItem(categoryID: "x", title: "a", url: nil, kind: "k", sizeBytes: 1,
                            safety: .probablyUnused, action: .moveToTrash, preselected: true)
        let b = CleanupItem(categoryID: "x", title: "b", url: nil, kind: "k", sizeBytes: 1,
                            safety: .regenerable, action: .moveToTrash, preselected: true)
        #expect(!a.preselected)
        #expect(b.preselected)
    }

    @Test func reportOnlyIsExcludedFromTotal() {
        let item = CleanupItem(categoryID: "x", title: "chrome", url: nil, kind: "k", sizeBytes: 100,
                               safety: .regenerable, action: .reportOnly)
        let group = ItemGroup(id: "g", title: "g", items: [item])
        #expect(item.excludedFromTotal)
        #expect(group.totalBytes == 0)
    }

    @Test func orphanLaunchServices() throws {
        let s = try Sandbox()
        let dir = try s.dir("LaunchDaemons")
        try (["Program": "/Applications/Gone.app/Contents/MacOS/gone"] as NSDictionary)
            .write(to: dir.appendingPathComponent("gone.plist"))
        try (["ProgramArguments": ["/bin/ls", "-l"]] as NSDictionary)
            .write(to: dir.appendingPathComponent("ok.plist"))
        try (["ProgramArguments": ["relative-tool"]] as NSDictionary)
            .write(to: dir.appendingPathComponent("relative.plist"))
        let orphans = LeftoversCategory.orphanServices(in: [dir])
        #expect(orphans.map(\.plist.lastPathComponent) == ["gone.plist"])
    }

    @Test func timeMachineDateFromName() {
        let d = TimeMachineStatus.date(fromName: "com.apple.TimeMachine.2026-11-01-041327.local")
        #expect(d != nil)
        #expect(TimeMachineStatus.date(fromName: "nothing") == nil)
    }
}

@Suite struct UnusedAppsTests {
    @Test func findsBundlesOneLevelDeepWithoutEnteringThem() throws {
        let s = try Sandbox()
        try s.dir("Applications/One.app/Contents")
        try s.dir("Applications/One.app/Contents/Helpers/Inner.app")   // dentro un bundle: no
        try s.dir("Applications/MAMP/MAMP.app")
        try s.dir("Applications/MAMP/deep/Deeper.app")                 // due livelli: no
        try s.dir("Applications/.Hidden.app")
        try s.file("Applications/readme.txt")
        let found = UnusedAppsCategory.bundles(in: [s.root.appendingPathComponent("Applications")])
        #expect(found.map(\.lastPathComponent) == ["MAMP.app", "One.app"])
    }

    @Test func usageCluesTakeMostRecentDate() throws {
        let s = try Sandbox()
        try s.file("Library/Preferences/com.x.app.plist", mtime: daysAgo(300))
        try s.dir("Library/Containers/com.x.app", mtime: daysAgo(400))
        try s.file("Library/Containers/com.x.app/Data/Library/Preferences/com.x.app.plist", mtime: daysAgo(30))
        try s.dir("Library/Containers/com.x.app", mtime: daysAgo(400))
        let date = try #require(UnusedAppsCategory.usageClues(bundleID: "com.x.app", library: s.root.appendingPathComponent("Library")))
        #expect(Int(Date().timeIntervalSince(date)) / 86400 == 30)
        #expect(UnusedAppsCategory.usageClues(bundleID: "com.none", library: s.root.appendingPathComponent("Library")) == nil)
        try s.dir("Library/Application Support/Postman", mtime: daysAgo(3))
        let byName = try #require(UnusedAppsCategory.usageClues(bundleID: "com.postmanlabs.mac", name: "Postman",
                                                                 library: s.root.appendingPathComponent("Library")))
        #expect(Int(Date().timeIntervalSince(byName)) / 86400 == 3)
    }

    @Test func informationalCategoryShowsSizeButCountsNothing() {
        let item = CleanupItem(categoryID: "unusedApps", title: "Big", url: nil, kind: "app", sizeBytes: 500,
                               safety: .userOwned, action: .reportOnly)
        let c = CategoryResult(id: "unusedApps", title: "App non usate", summary: "",
                               groups: [ItemGroup(id: "g", title: "g", items: [item])], threshold: nil, informational: true)
        #expect(c.totalBytes == 0)
        #expect(c.displayBytes == 500)
        #expect(c.status == .info)
        let report = ScanReport(date: Date(), disk: nil, categories: [c], timeMachine: TimeMachineStatus(latestBackup: nil, snapshots: []))
        #expect(report.recoverableBytes == 0)
    }
}

@Suite struct ScanReportTests {
    @Test func reportWithoutVersionIsRejected() throws {
        let old = #"{"date":"2026-11-03T15:00:00Z","categories":[],"timeMachine":{"snapshots":[]}}"#
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .iso8601
        #expect((try? dec.decode(ScanReport.self, from: Data(old.utf8))) == nil)
    }
}

@Suite struct PartialScanTests {
    @Test func scansOnlyTheRequestedCategory() async throws {
        let s = try Sandbox()
        try s.file("p/node_modules/a.js", bytes: 4096)
        try s.file("p/package-lock.json", mtime: daysAgo(400))
        try s.dir("p", mtime: daysAgo(400))
        let result = try #require(await Scanner.scan(categoryID: "dormantProjects", settings: ScanSettings(projectRoots: [s.root])))
        #expect(result.items.map(\.title) == ["p"])
        #expect(await Scanner.scan(categoryID: "nope") == nil)
    }

    @Test func replaceUpdatesOnlyThatCategory() {
        let a = CategoryResult(id: "a", title: "A", summary: "vecchio", groups: [], threshold: nil)
        let b = CategoryResult(id: "b", title: "B", summary: "b", groups: [], threshold: nil)
        var report = ScanReport(date: Date(), disk: nil, categories: [a, b], timeMachine: TimeMachineStatus(latestBackup: nil, snapshots: []))
        report.replace(CategoryResult(id: "a", title: "A", summary: "nuovo", groups: [], threshold: nil))
        #expect(report.categories.map(\.summary) == ["nuovo", "b"])
    }
}

@Suite struct GuidedCoreTests {
    @Test func logAppendsAndReadsNewestFirst() throws {
        let s = try Sandbox()
        let log = ActionLog(url: s.root.appendingPathComponent("Lustro/log.jsonl"))
        try log.append([LogEntry(category: "a", item: "~/x", action: "moveToTrash", bytes: 10, result: "ok", dryRun: true)])
        try log.append([LogEntry(category: "b", item: "~/y", action: "officialCommand", bytes: 20, result: "ok",
                                 command: "pnpm store prune", dryRun: true)])
        let entries = log.read()
        #expect(entries.map(\.category) == ["b", "a"])
        #expect(entries.filter { !$0.dryRun }.isEmpty)
        // Formato del §5.6: una riga JSON per azione, con dryRun.
        let text = try String(contentsOf: log.url, encoding: .utf8)
        #expect(text.split(separator: "\n").count == 2)
        #expect(text.contains(#""dryRun":true"#))
        #expect(text.contains(#""action":"moveToTrash""#))
    }

    @Test func backupRule() {
        let now = Date()
        let recent = TimeMachineStatus(latestBackup: now.addingTimeInterval(-86400), snapshots: [])
        let old = TimeMachineStatus(latestBackup: now.addingTimeInterval(-10 * 86400), snapshots: [])
        let none = TimeMachineStatus(latestBackup: nil, snapshots: [])
        #expect(BackupStatus.check(recent, maxAgeDays: 3, now: now).allowsNonRegenerable)
        #expect(!BackupStatus.check(old, maxAgeDays: 3, now: now).allowsNonRegenerable)
        #expect(BackupStatus.check(none, maxAgeDays: 3, now: now) == .unknown)
    }

    @Test func settingsSurviveMissingFieldsAndRoundTrip() throws {
        let old = Data(#"{"dormantDays": 90}"#.utf8)
        let decoded = try JSONDecoder().decode(ScanSettings.self, from: old)
        #expect(decoded.dormantDays == 90)
        #expect(decoded.requiredBackupDays == 3)
        #expect(decoded.dryRun)

        let defaults = UserDefaults(suiteName: "lustro-tests-\(UUID().uuidString)")!
        var s = ScanSettings()
        s.thresholdsGB["appCaches"] = 8
        s.save(to: defaults)
        let loaded = ScanSettings.load(from: defaults)
        #expect(loaded == s)
        #expect(loaded.threshold("appCaches", default: 5 * GB.one) == 8 * GB.one)
        #expect(loaded.threshold("dormantProjects", default: 5 * GB.one) == 5 * GB.one)
    }

    @Test func manualCheckSeesRemovedItems() throws {
        let s = try Sandbox()
        let dir = try s.dir("p/node_modules")
        let item = CleanupItem(categoryID: "x", title: "p", url: dir, kind: "node_modules", sizeBytes: 1,
                               safety: .regenerable, action: .moveToTrash)
        #expect(ManualCheck.status(item) == .present)
        try s.fm.removeItem(at: dir)
        #expect(ManualCheck.status(item) == .removed)
        #expect(item.key == dir.path)
    }
}

@Suite struct PermissionsTests {
    @Test func probeReportsEveryCandidate() {
        let results = Permissions.probe()
        #expect(results.count >= 5)
        #expect(results.allSatisfy { ["leggibile", "non esiste"].contains($0.result) || $0.result.hasPrefix("errore") })
    }
}

@Suite struct LogClearTests {
    @Test func clearEmptiesOnlyTheLog() throws {
        let s = try Sandbox()
        let log = ActionLog(url: s.root.appendingPathComponent("log.jsonl"))
        try log.append([LogEntry(category: "a", item: "x", action: "moveToTrash", bytes: 1, result: "ok", dryRun: true)])
        try log.clear()
        #expect(log.read().isEmpty)
        try log.append([LogEntry(category: "b", item: "y", action: "moveToTrash", bytes: 1, result: "ok", dryRun: true)])
        #expect(log.read().map(\.category) == ["b"])
    }
}

@Suite struct SchedulingTests {
    var calendar: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "Europe/Rome")!
        return c
    }
    func date(_ s: String) -> Date {
        let f = DateFormatter()
        f.calendar = calendar
        f.timeZone = calendar.timeZone
        f.dateFormat = "yyyy-MM-dd HH:mm"
        return f.date(from: s)!
    }

    @Test func nextMondayAtTen() {
        let rule = ScheduleRule(weekday: 2, hour: 10)
        // 3 novembre 2026 è un martedì.
        #expect(rule.next(after: date("2026-11-03 16:00"), calendar: calendar) == date("2026-11-09 10:00"))
        #expect(rule.next(after: date("2026-11-09 09:59"), calendar: calendar) == date("2026-11-09 10:00"))
    }

    @Test func dailyAtFourOrAtWakeUp() {
        let rule = ScheduleRule(hour: 4)
        #expect(rule.next(after: date("2026-11-03 16:00"), calendar: calendar) == date("2026-11-04 04:00"))
        let last = date("2026-11-03 04:01")
        #expect(!rule.isDue(now: date("2026-11-03 23:00"), lastRun: last, firstSeen: last, calendar: calendar))
        #expect(rule.isDue(now: date("2026-11-04 04:05"), lastRun: last, firstSeen: last, calendar: calendar))
        // Mac in stop di notte: parte al risveglio, e poi non di nuovo fino a domani.
        #expect(rule.isDue(now: date("2026-11-04 08:30"), lastRun: last, firstSeen: last, calendar: calendar))
        #expect(!rule.isDue(now: date("2026-11-04 12:00"), lastRun: date("2026-11-04 08:31"), firstSeen: last, calendar: calendar))
    }

    @Test func oldSettingsMoveToNightlyButNewChoicesStay() throws {
        let old = try JSONDecoder().decode(ScanSettings.self, from: Data(#"{"autoCheckHour": 10, "autoCheckWeekday": 2}"#.utf8))
        #expect(old.autoCheckDaily && old.autoCheckHour == 4)
        let chosen = try JSONDecoder().decode(ScanSettings.self, from: Data(#"{"autoCheckHour": 22, "autoCheckDaily": false}"#.utf8))
        #expect(!chosen.autoCheckDaily && chosen.autoCheckHour == 22)
    }

    @Test func dueAfterTheAppointmentEvenIfMissed() {
        let rule = ScheduleRule(weekday: 2, hour: 10)
        let firstSeen = date("2026-11-03 16:00")
        #expect(!rule.isDue(now: date("2026-11-05 12:00"), lastRun: nil, firstSeen: firstSeen, calendar: calendar))
        #expect(rule.isDue(now: date("2026-11-09 10:05"), lastRun: nil, firstSeen: firstSeen, calendar: calendar))
        // Mac spento lunedì: parte martedì.
        #expect(rule.isDue(now: date("2026-11-10 08:00"), lastRun: date("2026-11-02 10:00"), firstSeen: firstSeen, calendar: calendar))
        // Già fatto questo lunedì: non di nuovo.
        #expect(!rule.isDue(now: date("2026-11-09 15:00"), lastRun: date("2026-11-09 10:01"), firstSeen: firstSeen, calendar: calendar))
    }
}

@Suite struct NotificationPlannerTests {
    func item(_ cat: String, _ path: String, bytes: Int64 = 1) -> CleanupItem {
        CleanupItem(categoryID: cat, title: (path as NSString).lastPathComponent, url: URL(fileURLWithPath: path), kind: "k",
                    sizeBytes: bytes, safety: cat == "leftovers" ? .probablyUnused : .regenerable, action: .moveToTrash)
    }
    func report(_ categories: [CategoryResult]) -> ScanReport {
        ScanReport(date: Date(), disk: nil, categories: categories, timeMachine: TimeMachineStatus(latestBackup: nil, snapshots: []))
    }
    func leftovers(_ paths: [String]) -> CategoryResult {
        CategoryResult(id: "leftovers", title: "Residui di app", summary: "",
                       groups: [ItemGroup(id: "g", title: "g", items: paths.map { item("leftovers", $0) })], threshold: nil)
    }

    @Test func aboveThresholdOnlyByDefault() {
        let big = CategoryResult(id: "dormantProjects", title: "Progetti dormienti", summary: "28 cartelle",
                                 groups: [ItemGroup(id: "g", title: "g", items: [item("dormantProjects", "/p/node_modules", bytes: 6 * GB.one)])],
                                 threshold: 5 * GB.one)
        let small = CategoryResult(id: "packageManagers", title: "Package manager", summary: "",
                                   groups: [ItemGroup(id: "g", title: "g", items: [item("packageManagers", "/x", bytes: GB.one)])],
                                   threshold: 5 * GB.one)
        let n = NotificationPlanner.notices(previous: nil, current: report([big, small]), settings: ScanSettings(), lastMonthlySummary: nil)
        #expect(n.map(\.id) == ["above.dormantProjects"])
        #expect(n[0].categoryID == "dormantProjects")

        let calm = NotificationPlanner.notices(previous: nil, current: report([small]),
                                               settings: ScanSettings(notifyOnlyAboveThreshold: false), lastMonthlySummary: nil)
        #expect(calm.map(\.id) == ["ok"])
    }

    @Test func aboveThresholdIsNotRepeatedEveryDay() {
        func projects(_ gb: Int64) -> CategoryResult {
            CategoryResult(id: "dormantProjects", title: "Progetti dormienti", summary: "",
                           groups: [ItemGroup(id: "g", title: "g", items: [item("dormantProjects", "/p/node_modules", bytes: gb * GB.one)])],
                           threshold: 5 * GB.one)
        }
        func notices(_ before: Int64, _ now: Int64, onlyAbove: Bool = true) -> [String] {
            NotificationPlanner.notices(previous: report([projects(before)]), current: report([projects(now)]),
                                        settings: ScanSettings(notifyOnlyAboveThreshold: onlyAbove), lastMonthlySummary: nil).map(\.id)
        }
        #expect(notices(1, 6) == ["above.dormantProjects"])   // ha appena superato la soglia
        #expect(notices(6, 7) == [])                           // ci resta: niente doppioni
        #expect(notices(6, 11) == ["above.dormantProjects"])   // peggiora: oltre il doppio
        #expect(notices(6, 1, onlyAbove: false) == ["ok"])     // è tornata in ordine
        #expect(notices(1, 1, onlyAbove: false) == [])         // in ordine anche ieri
    }

    @Test func notifiesOnlyNewLeftovers() {
        let before = report([leftovers(["/a"])])
        let after = report([leftovers(["/a", "/b"])])
        let n = NotificationPlanner.notices(previous: before, current: after, settings: ScanSettings(), lastMonthlySummary: nil)
        #expect(n.map(\.id) == ["leftovers.new"])
        #expect(n[0].body == "b")
        #expect(NotificationPlanner.notices(previous: after, current: after, settings: ScanSettings(), lastMonthlySummary: nil).isEmpty)
    }

    @Test func forgottenFilesOncePerMonth() {
        let forgotten = CategoryResult(id: "forgottenFiles", title: "File dimenticati", summary: "2 download vecchi",
                                       groups: [ItemGroup(id: "g", title: "g", items: [item("forgottenFiles", "/d")])],
                                       threshold: nil, informational: false)
        let now = Date()
        #expect(NotificationPlanner.notices(previous: nil, current: report([forgotten]), settings: ScanSettings(),
                                            lastMonthlySummary: nil, now: now).map(\.id) == ["forgotten.monthly"])
        #expect(NotificationPlanner.notices(previous: nil, current: report([forgotten]), settings: ScanSettings(),
                                            lastMonthlySummary: now, now: now).isEmpty)
    }
}

@Suite struct PackageManagerRulesTests {
    @Test func swiftPMConfigurationIsNeverCleaned() {
        let paths = PackageManagersCategory.tools.flatMap(\.paths).map(\.path)
        #expect(paths.contains(Paths.inHome("Library/Caches/org.swift.swiftpm").path))
        #expect(!paths.contains(Paths.inHome("Library/org.swift.swiftpm").path))
        let spm = PackageManagersCategory.tools.first { $0.name == "Swift PM" }
        #expect(spm?.requiresClosedApp == "com.apple.dt.Xcode")
    }

    @Test func everyToolUsesOfficialCommandOrCachesFolder() {
        for tool in PackageManagersCategory.tools {
            for path in tool.paths {
                #expect(PackageManagersCategory.isAllowed(action: tool.action, url: path), "\(tool.name): \(path.path)")
            }
        }
    }

    @Test func ruleRejectsAnythingElse() {
        let caches = Paths.inHome("Library/Caches")
        #expect(PackageManagersCategory.isAllowed(action: .emptyFolderContents, url: caches.appendingPathComponent("org.swift.swiftpm")))
        #expect(!PackageManagersCategory.isAllowed(action: .emptyFolderContents, url: Paths.inHome("Library/org.swift.swiftpm")))
        #expect(!PackageManagersCategory.isAllowed(action: .moveToTrash, url: caches))                       // la cartella intera no
        #expect(!PackageManagersCategory.isAllowed(action: .moveToTrash, url: Paths.inHome("Library/CachesX/x")))
        #expect(!PackageManagersCategory.isAllowed(action: .moveToTrash, url: caches.appendingPathComponent("../Preferences")))
        #expect(PackageManagersCategory.isAllowed(action: .officialCommand(["npm", "cache", "clean", "--force"]), url: Paths.inHome(".npm")))
    }
}

@Suite struct LeftoverDateTests {
    @Test func lastModifiedLooksInsideTheFolder() throws {
        let s = try Sandbox()
        try s.file("Container/Data/Library/Preferences/x.plist", mtime: daysAgo(10))
        try s.dir("Container/Data/Library/Preferences", mtime: daysAgo(500))
        try s.dir("Container/Data/Library", mtime: daysAgo(500))
        try s.dir("Container/Data", mtime: daysAgo(500))
        try s.dir("Container", mtime: daysAgo(500))
        let date = try #require(LeftoversCategory.lastModified(s.root.appendingPathComponent("Container")))
        #expect(Int(Date().timeIntervalSince(date)) / 86400 == 10)
    }
}

@Suite struct ExpoCacheTests {
    @Test func cleansOnlyKnownCaches() {
        let (clean, _) = AppCacheRules.expo.resolve(nil)
        let expected = ["ios-simulator-app-cache", "android-apk-cache", "expo-go", "versions-cache", "schema-cache", "native-modules-cache"]
            .map { Paths.inHome(".expo/\($0)").path } + [FileManager.default.temporaryDirectory.appendingPathComponent("metro-cache").path]
        #expect(clean.map(\.url.path) == expected)
        #expect(clean.allSatisfy { $0.safety == .regenerable })
    }

    @Test func everyCacheIsInsideTheAllowedRoots() {
        let guardian = SafetyGuard(policy: PathPolicy(), roots: AppCachesCategory().allowedRoots)
        for target in AppCacheRules.expo.resolve(nil).clean {
            #expect(guardian.refusal(for: target.url) == nil, "\(target.url.path)")
        }
    }

    @Test func loginAndCertificatesAreRefused() {
        let guardian = SafetyGuard(policy: PathPolicy(), roots: AppCachesCategory().allowedRoots)
        for path in [".expo", ".expo/state.json", ".expo/codesigning"] {
            #expect(guardian.refusal(for: Paths.inHome(path)) == "fuori dalle cartelle della categoria", "\(path)")
        }
        #expect(guardian.refusal(for: FileManager.default.temporaryDirectory) == "fuori dalle cartelle della categoria")
    }
}
