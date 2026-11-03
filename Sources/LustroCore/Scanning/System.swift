import CoreServices
import Darwin
import Foundation

/// Esegue comandi esterni in sola lettura: argomenti in array, mai una stringa passata alla shell (§5.4).
public enum Shell {
    public struct Output: Sendable {
        public let status: Int32
        public let stdout: String
        public let stderr: String
    }

    /// Le cartelle in cui cercare gli eseguibili: un'app avviata dal Finder non eredita il `PATH` della shell.
    public static var searchPaths: [String] {
        var dirs = ["/opt/homebrew/bin", "/usr/local/bin", "/usr/bin", "/bin", "/usr/sbin", "/sbin",
                    Paths.inHome(".volta/bin").path, Paths.inHome(".bun/bin").path]
        let nvm = Paths.inHome(".nvm/versions/node")
        if let versions = try? FileManager.default.contentsOfDirectory(atPath: nvm.path) {
            dirs += versions.sorted().reversed().map { nvm.appendingPathComponent($0).appendingPathComponent("bin").path }
        }
        return dirs
    }

    public static func which(_ tool: String) -> URL? {
        for dir in searchPaths {
            let path = (dir as NSString).appendingPathComponent(tool)
            if FileManager.default.isExecutableFile(atPath: path) { return URL(fileURLWithPath: path) }
        }
        return nil
    }

    @discardableResult
    public static func run(_ executable: URL, _ args: [String], environment: [String: String] = [:],
                           currentDirectory: URL? = nil, timeout: TimeInterval = 300) -> Output? {
        let p = Process()
        p.executableURL = executable
        p.arguments = args
        if let currentDirectory { p.currentDirectoryURL = currentDirectory }
        var env = ProcessInfo.processInfo.environment
        env["PATH"] = searchPaths.joined(separator: ":")
        env.merge(environment) { $1 }
        p.environment = env
        let out = Pipe(), err = Pipe()
        p.standardOutput = out
        p.standardError = err
        p.standardInput = FileHandle.nullDevice
        do { try p.run() } catch { return nil }

        // Si leggono le pipe mentre il processo gira, altrimenti un output grande lo blocca.
        nonisolated(unsafe) var outData = Data(), errData = Data()
        let reader = DispatchGroup()
        reader.enter()
        DispatchQueue.global().async { outData = out.fileHandleForReading.readDataToEndOfFile(); reader.leave() }
        reader.enter()
        DispatchQueue.global().async { errData = err.fileHandleForReading.readDataToEndOfFile(); reader.leave() }

        let deadline = Date().addingTimeInterval(timeout)
        while p.isRunning && Date() < deadline { usleep(20_000) }
        if p.isRunning { p.terminate() }
        p.waitUntilExit()
        reader.wait()
        return Output(status: p.terminationStatus,
                      stdout: String(decoding: outData, as: UTF8.self),
                      stderr: String(decoding: errData, as: UTF8.self))
    }

    public static func run(_ tool: String, _ args: [String], environment: [String: String] = [:]) -> Output? {
        guard let exe = tool.hasPrefix("/") ? URL(fileURLWithPath: tool) : which(tool) else { return nil }
        return run(exe, args, environment: environment)
    }
}

/// Lettura di plist, come `plutil -extract <key> raw`.
public enum Plist {
    public static func read(_ url: URL) -> [String: Any]? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return (try? PropertyListSerialization.propertyList(from: data, format: nil)) as? [String: Any]
    }

    public static func string(_ url: URL, _ key: String) -> String? {
        read(url)?[key] as? String
    }
}

/// Spotlight, con le stesse query dello script.
public enum Spotlight {
    /// Percorsi che soddisfano una query (`mdfind [-onlyin dir] query`).
    public static func find(_ query: String, onlyIn: URL? = nil) -> [String] {
        var args: [String] = []
        if let onlyIn { args += ["-onlyin", onlyIn.path] }
        args.append(query)
        guard let out = Shell.run(URL(fileURLWithPath: "/usr/bin/mdfind"), args) else { return [] }
        return out.stdout.split(separator: "\n").map(String.init)
    }

    /// Esiste qualcosa di indicizzato con questo bundle ID?
    public static func hasBundle(_ bundleID: String) -> Bool {
        // L'ID viene da un nome di cartella: niente apici, che chiuderebbero la query.
        guard !bundleID.contains("'"), !bundleID.contains("\\") else { return false }
        return !find("kMDItemCFBundleIdentifier == '\(bundleID)'").isEmpty
    }

    /// `kMDItemLastUsedDate` di un file, se Spotlight lo conosce.
    public static func lastUsedDate(_ path: String) -> Date? {
        date(path, kMDItemLastUsedDate)
    }

    public static func date(_ path: String, _ attribute: CFString) -> Date? {
        guard let item = MDItemCreate(nil, path as CFString),
              let value = MDItemCopyAttribute(item, attribute) else { return nil }
        return value as? Date
    }
}

public struct DiskInfo: Codable, Sendable {
    public let totalBytes: Int64
    public let freeBytes: Int64
    public let usedBytes: Int64

    /// Capacità e spazio libero come `df /`. "Usato" è tutto ciò che non è libero nel contenitore APFS
    /// (sistema, dati e snapshot), non solo il volume di sistema che `df` mostra nella colonna Used.
    public static func root() -> DiskInfo? {
        var s = statfs()
        guard statfs("/", &s) == 0 else { return nil }
        let bsize = Int64(s.f_bsize)
        return DiskInfo(totalBytes: Int64(s.f_blocks) * bsize,
                        freeBytes: Int64(s.f_bavail) * bsize,
                        usedBytes: Int64(s.f_blocks - s.f_bavail) * bsize)
    }
}
