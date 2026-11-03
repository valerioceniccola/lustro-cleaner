import Foundation

public enum Permissions {
    /// La pagina di Impostazioni di Sistema dove si concede l'Accesso completo al disco.
    public static let fullDiskAccessSettings = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles")!

    /// Percorsi protetti dall'Accesso completo al disco, con l'esito di un tentativo di lettura.
    public static func probe() -> [(path: String, result: String)] {
        let candidates = [
            Paths.inHome("Library/Application Support/com.apple.TCC/TCC.db").path,
            "/Library/Preferences/com.apple.TimeMachine.plist",
            Paths.inHome("Library/Safari").path,
            Paths.inHome("Library/Mail").path,
            Paths.inHome("Library/Messages").path,
            Paths.inHome(".Trash").path,
            Paths.inHome("Library/Application Support/MobileSync/Backup").path,
        ]
        return candidates.map { path in
            var isDir: ObjCBool = false
            guard FileManager.default.fileExists(atPath: path, isDirectory: &isDir) else { return (path, "non esiste") }
            if isDir.boolValue {
                do { _ = try FileManager.default.contentsOfDirectory(atPath: path); return (path, "leggibile") }
                catch { return (path, "errore: \((error as NSError).underlyingErrors.first?.localizedDescription ?? error.localizedDescription)") }
            }
            do { let h = try FileHandle(forReadingFrom: URL(fileURLWithPath: path)); try h.close(); return (path, "leggibile") }
            catch { return (path, "errore: \((error as NSError).underlyingErrors.first?.localizedDescription ?? error.localizedDescription)") }
        }
    }

    /// Vero se Lustro legge le cartelle protette dall'Accesso completo al disco.
    /// Si guardano più percorsi perché nessuno esiste su ogni Mac (e su macOS 27 il database TCC non è nemmeno visibile):
    /// basta che uno di quelli presenti sia leggibile. Senza il permesso, tutti danno "Operation not permitted".
    public static var hasFullDiskAccess: Bool {
        let results = probe().filter { $0.result != "non esiste" }
        return results.contains { $0.result == "leggibile" }
    }
}
