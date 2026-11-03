import Foundation

/// Formattazione delle dimensioni con le stesse regole di `human()` nello script:
/// sopra 1 GB una cifra decimale, sopra 1 MB nessuna, sotto in KB. Unità binarie.
public enum ByteFormat {
    /// "8,0 GB" (virgola italiana) per l'app.
    public static func string(_ bytes: Int64) -> String {
        script(kilobytes: (bytes + 1023) / 1024).replacingOccurrences(of: ".", with: ",")
    }

    /// "8.0 GB", identico allo script, a partire dai KB di `du -sk`.
    public static func script(kilobytes k: Int64) -> String {
        if k >= 1_048_576 { return String(format: "%.1f GB", Double(k) / 1_048_576) }
        if k >= 1024 { return String(format: "%.0f MB", Double(k) / 1024) }
        return "\(k) KB"
    }
}
