import Foundation

/// Le sole operazioni con effetti sul disco. Passano tutte da qui, così nei test si usa una versione finta
/// e nessun test tocca la home reale (§8).
public protocol FileOperations: Sendable {
    /// Sposta nel Cestino e restituisce dove è finito l'elemento.
    func trash(_ url: URL) throws -> URL?
    /// Esegue un comando, con gli argomenti in array e mai attraverso una shell (§5.4).
    func run(_ executable: URL, _ args: [String], environment: [String: String], currentDirectory: URL) -> Shell.Output?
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
}
