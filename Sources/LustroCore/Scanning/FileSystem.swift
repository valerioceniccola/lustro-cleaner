import Darwin
import Foundation

public enum Paths {
    public static var home: URL { FileManager.default.homeDirectoryForCurrentUser }

    public static func inHome(_ relative: String) -> URL {
        home.appendingPathComponent(relative)
    }

    /// `/Users/x/Developer/a` → `~/Developer/a`, come `short()` nello script.
    public static func short(_ path: String) -> String {
        let h = home.path
        if path == h { return "~" }
        if path.hasPrefix(h + "/") { return "~" + path.dropFirst(h.count) }
        return path
    }
}

/// I campi di `lstat` che servono alla scansione. Non segue mai i link simbolici.
public struct FileStat: Sendable {
    public let mode: mode_t
    public let inode: UInt64
    public let device: Int32
    public let links: UInt16
    public let blocks: Int64          // unità da 512 byte
    public let logicalSize: Int64
    public let mtime: Int             // secondi, come `stat -f %m`

    public var isDirectory: Bool { mode & S_IFMT == S_IFDIR }
    public var isRegularFile: Bool { mode & S_IFMT == S_IFREG }
    public var isSymlink: Bool { mode & S_IFMT == S_IFLNK }
    public var modificationDate: Date { Date(timeIntervalSince1970: TimeInterval(mtime)) }

    init(_ st: stat) {
        mode = st.st_mode
        inode = st.st_ino
        device = st.st_dev
        links = st.st_nlink
        blocks = st.st_blocks
        logicalSize = st.st_size
        mtime = st.st_mtimespec.tv_sec
    }

    public static func lstat(_ path: String) -> FileStat? {
        var st = stat()
        guard Darwin.lstat(path, &st) == 0 else { return nil }
        return FileStat(st)
    }
}

/// Esiste, seguendo i link (come `[ -e ]`).
func exists(_ path: String) -> Bool {
    access(path, F_OK) == 0
}

func isDirectory(_ path: String) -> Bool {
    var isDir: ObjCBool = false
    return FileManager.default.fileExists(atPath: path, isDirectory: &isDir) && isDir.boolValue
}

/// Le sottocartelle dirette (come `"$dir"/*/`, senza le nascoste). `nil` se la cartella non è leggibile.
func subdirectories(of url: URL) -> [URL]? {
    guard let names = try? FileManager.default.contentsOfDirectory(atPath: url.path) else { return nil }
    return names.sorted()
        .filter { !$0.hasPrefix(".") }
        .map { url.appendingPathComponent($0) }
        .filter { isDirectory($0.path) }
}
