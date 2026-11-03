import Foundation

public enum Permissions {
    /// La pagina di Impostazioni di Sistema dove si concede l'Accesso completo al disco.
    public static let fullDiskAccessSettings = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles")!

    /// Il database dei permessi è leggibile solo con l'Accesso completo al disco: se si apre, il permesso c'è.
    public static var hasFullDiskAccess: Bool {
        let tcc = Paths.inHome("Library/Application Support/com.apple.TCC/TCC.db")
        guard let handle = try? FileHandle(forReadingFrom: tcc) else { return false }
        try? handle.close()
        return true
    }
}
