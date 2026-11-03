import Foundation

/// 6 · File dimenticati — `userOwned`, solo elenco.
public struct ForgottenFilesCategory: CleanupCategory {
    public let id = "forgottenFiles"
    public let title = "File dimenticati"
    public static let bigFileBytes: Int64 = 1_073_741_824
    public static let oldBackupDays = 182

    public init() {}

    static var downloads: URL { Paths.inHome("Downloads") }
    static var mobileBackups: URL { Paths.inHome("Library/Application Support/MobileSync/Backup") }

    public var allowedRoots: [URL] { [Paths.home] }

    public struct BigFile: Sendable {
        public let url: URL
        public let logicalBytes: Int64
        public let lastUsed: Date
    }

    /// File oltre 1 GB da Spotlight, esclusa `~/Library`, non aperti da più di `days` giorni.
    public static func bigFiles(days: Int, now: Date = Date()) -> [BigFile] {
        let home = Paths.home
        let library = home.path + "/Library/"
        return Spotlight.find("kMDItemFSSize > \(bigFileBytes)", onlyIn: home).compactMap { path in
            guard !path.hasPrefix(library), isRegular(path), let st = FileStat.lstat(path) else { return nil }
            let lastUsed = Spotlight.lastUsedDate(path) ?? st.modificationDate
            guard Int(now.timeIntervalSince(lastUsed)) / 86400 >= days else { return nil }
            return BigFile(url: URL(fileURLWithPath: path), logicalBytes: st.logicalSize, lastUsed: lastUsed)
        }
    }

    /// Come `[ -f ]`: file regolare, seguendo i link.
    static func isRegular(_ path: String) -> Bool {
        var isDir: ObjCBool = false
        return FileManager.default.fileExists(atPath: path, isDirectory: &isDir) && !isDir.boolValue
    }

    public struct OldDownload: Sendable {
        public let url: URL
        public let modified: Date
    }

    /// Elementi in `~/Downloads` più vecchi di `days` giorni (come `find -mtime +days`). `nil` se non leggibile.
    public static func oldDownloads(days: Int, now: Date = Date()) -> [OldDownload]? {
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: downloads.path) else { return nil }
        let limit = TimeInterval(days * 86400)
        return names.filter { !$0.hasPrefix(".") }.compactMap { name in
            let url = downloads.appendingPathComponent(name)
            guard let st = FileStat.lstat(url.path), now.timeIntervalSince(st.modificationDate) > limit else { return nil }
            return OldDownload(url: url, modified: st.modificationDate)
        }
    }

    public struct DeviceBackup: Sendable {
        public let url: URL
        public let deviceName: String
        public let lastBackup: Date?
    }

    /// Backup di iPhone/iPad. `nil` se la cartella esiste ma non è leggibile.
    public static func deviceBackups() -> [DeviceBackup]? {
        guard exists(mobileBackups.path) else { return [] }
        guard let dirs = subdirectories(of: mobileBackups) else { return nil }
        return dirs.map { d in
            let info = Plist.read(d.appendingPathComponent("Info.plist"))
            return DeviceBackup(url: d, deviceName: info?["Device Name"] as? String ?? d.lastPathComponent,
                                lastBackup: info?["Last Backup Date"] as? Date)
        }
    }

    public func scan(settings: ScanSettings) async throws -> CategoryResult {
        let now = Date()
        var notes: [String] = []

        let big = Self.bigFiles(days: settings.bigFileDays, now: now).map { f in
            CleanupItem(categoryID: id, title: f.url.lastPathComponent, url: f.url, kind: "file grande",
                        sizeBytes: f.logicalBytes, lastActivity: f.lastUsed,
                        safety: .userOwned, action: .moveToTrash)
        }.sorted { $0.sizeBytes > $1.sizeBytes }

        var downloads: [CleanupItem] = []
        if let old = Self.oldDownloads(days: settings.downloadDays, now: now) {
            let sizes = await SizeCalculator.allocatedBytes(old.map(\.url))
            downloads = zip(old, sizes).map { d, size in
                CleanupItem(categoryID: id, title: d.url.lastPathComponent, url: d.url, kind: "Download",
                            sizeBytes: size ?? 0, lastActivity: d.modified, safety: .userOwned, action: .moveToTrash)
            }.sorted { $0.sizeBytes > $1.sizeBytes }
        } else {
            notes.append("~/Downloads non leggibile.")
        }

        var backups: [CleanupItem] = []
        if let list = Self.deviceBackups() {
            let sizes = await SizeCalculator.allocatedBytes(list.map(\.url))
            backups = zip(list, sizes).map { b, size in
                let old = b.lastBackup.map { Int(now.timeIntervalSince($0)) / 86400 > Self.oldBackupDays } ?? false
                return CleanupItem(categoryID: id, title: b.deviceName, url: b.url, kind: "Backup dispositivo",
                                   sizeBytes: size ?? 0, lastActivity: b.lastBackup, safety: .userOwned,
                                   action: .reportOnly, note: old ? "più vecchio di 6 mesi" : nil)
            }
        } else {
            notes.append("Backup di iPhone/iPad non leggibili: serve l'Accesso completo al disco.")
        }

        var parts: [String] = []
        parts.append(downloads.isEmpty ? "nessun download vecchio" : "\(downloads.count) download vecchi")
        parts.append(big.isEmpty ? "nessun file grande" : "\(big.count) file grandi")
        return CategoryResult(
            id: id, title: title, summary: parts.joined(separator: ", "),
            groups: [
                ItemGroup(id: "big", title: "File oltre 1 GB non aperti da più di \(settings.bigFileDays) giorni", items: big),
                ItemGroup(id: "downloads", title: "Download più vecchi di \(settings.downloadDays) giorni", items: downloads),
                ItemGroup(id: "backups", title: "Backup di iPhone/iPad", items: backups),
            ],
            notes: notes, threshold: nil)
    }
}
