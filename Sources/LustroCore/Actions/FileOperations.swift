import Darwin
import Foundation

/// Le sole operazioni con effetti sul disco. Passano tutte da qui, così nei test si usa una versione finta
/// e nessun test tocca la home reale (§8).
public protocol FileOperations: Sendable {
    /// Sposta nel Cestino e restituisce dove è finito l'elemento.
    func trash(_ url: URL) throws -> URL?
    /// Esegue un comando, con gli argomenti in array e mai attraverso una shell (§5.4).
    func run(_ executable: URL, _ args: [String], environment: [String: String], currentDirectory: URL) -> Shell.Output?
    /// Elimina definitivamente. Si usa solo per svuotare il Cestino, su richiesta esplicita.
    func remove(_ url: URL) throws
    /// Toglie i blocchi (file «bloccati» nel Finder, cartelle senza permesso di scrittura) dentro un elemento del Cestino.
    func unlock(_ url: URL)
    /// Disattiva un LaunchAgent dell'utente (`launchctl bootout gui/<uid>`). Se non era caricato, va bene lo stesso.
    func bootoutUserAgent(_ plist: URL)
    /// LaunchAgent/Daemon di sistema: lo disattiva e lo sposta nel Cestino dell'utente come amministratore.
    /// macOS chiede la password. Restituisce dove è finito.
    func adminUnloadAndTrash(_ plist: URL) throws -> URL
}

public struct SystemFileOperations: FileOperations {
    public init() {}

    public func trash(_ url: URL) throws -> URL? {
        var resulting: NSURL?
        try FileManager.default.trashItem(at: url, resultingItemURL: &resulting)
        return resulting as URL?
    }

    public func run(_ executable: URL, _ args: [String], environment: [String: String], currentDirectory: URL) -> Shell.Output? {
        Shell.run(executable, args, environment: environment, currentDirectory: currentDirectory, timeout: 300)
    }

    public func remove(_ url: URL) throws {
        try FileManager.default.removeItem(at: url)
    }

    public func bootoutUserAgent(_ plist: URL) {
        Shell.run(URL(fileURLWithPath: "/bin/launchctl"), ["bootout", "gui/\(getuid())", plist.path], timeout: 30)
    }

    public func adminUnloadAndTrash(_ plist: URL) throws -> URL {
        let path = plist.path
        // Il comando si costruisce solo da percorsi già validati (§3): niente virgolette, barre rovesciate o a capo.
        guard path.hasSuffix(".plist"),
              ["/Library/LaunchAgents/", "/Library/LaunchDaemons/"].contains(where: { path.hasPrefix($0) && !path.dropFirst($0.count).contains("/") }),
              !path.contains("\""), !path.contains("\\"), !path.contains("\n") else {
            throw CocoaError(.fileWriteInvalidFileName)
        }
        let dest = Paths.inHome(".Trash").appendingPathComponent(plist.lastPathComponent)
        let finalDest = FileManager.default.fileExists(atPath: dest.path)
            ? Paths.inHome(".Trash").appendingPathComponent("\(plist.deletingPathExtension().lastPathComponent) \(Int(Date().timeIntervalSince1970)).plist")
            : dest
        let domain = path.hasPrefix("/Library/LaunchDaemons/") ? "system" : "gui/\(getuid())"
        let script = """
        set p to "\(path)"
        set d to "\(finalDest.path)"
        do shell script "/bin/launchctl bootout \(domain) " & quoted form of p & " ; /bin/mv -n " & quoted form of p & " " & quoted form of d & " && /usr/sbin/chown $(id -u " & quoted form of "\(NSUserName())" & ") " & quoted form of d with administrator privileges
        """
        // NSAppleScript va eseguito sul thread principale; da lì direttamente, altrove con sync.
        let run: @Sendable () -> String? = {
            var error: NSDictionary?
            let ok = NSAppleScript(source: script)?.executeAndReturnError(&error) != nil
            return ok ? nil : (error?[NSAppleScript.errorMessage] as? String) ?? "operazione annullata"
        }
        let failure = Thread.isMainThread ? run() : DispatchQueue.main.sync(execute: run)
        guard failure == nil, !FileManager.default.fileExists(atPath: path) else {
            throw CocoaError(.fileWriteNoPermission, userInfo: [NSLocalizedDescriptionKey: failure ?? "il file è ancora al suo posto"])
        }
        return finalDest
    }

    public func unlock(_ url: URL) {
        // -h: sui link agisce sul link, mai sulla destinazione.
        Shell.run(URL(fileURLWithPath: "/usr/bin/chflags"), ["-R", "-h", "nouchg,nouappnd", url.path], timeout: 120)
        Shell.run(URL(fileURLWithPath: "/bin/chmod"), ["-R", "-h", "u+rwX", url.path], timeout: 120)
    }
}
