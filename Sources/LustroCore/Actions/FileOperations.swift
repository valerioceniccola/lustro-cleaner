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

    public func unlock(_ url: URL) {
        // -h: sui link agisce sul link, mai sulla destinazione.
        Shell.run(URL(fileURLWithPath: "/usr/bin/chflags"), ["-R", "-h", "nouchg,nouappnd", url.path], timeout: 120)
        Shell.run(URL(fileURLWithPath: "/bin/chmod"), ["-R", "-h", "u+rwX", url.path], timeout: 120)
    }
}
