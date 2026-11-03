import Darwin
import Foundation

/// Dimensione allocata di un percorso, con la stessa semantica di `du -sk`:
/// - blocchi realmente allocati (`st_blocks`, lo stesso dato di `.totalFileAllocatedSizeKey`), compressione APFS inclusa;
/// - ogni inode con più hardlink contato una volta sola per misura (gli hardlink di pnpm non gonfiano i numeri);
/// - i link simbolici non si seguono mai;
/// - le cartelle non leggibili contano zero, e se non è leggibile la radice il risultato è `nil` ("non leggibile").
///
/// Si usa `fts` invece di `FileManager.enumerator` perché è più veloce e dà esattamente i numeri di `du`.
public enum SizeCalculator {
    /// Byte allocati, o `nil` se il percorso non esiste o non è leggibile.
    public static func allocatedBytes(_ url: URL) -> Int64? {
        allocatedBlocks(url.path).map { $0 * 512 }
    }

    /// Kilobyte come li stampa `du -sk` (arrotondati per eccesso).
    public static func kilobytes(_ url: URL) -> Int64? {
        allocatedBlocks(url.path).map { ($0 + 1) / 2 }
    }

    /// Misura più percorsi in parallelo, mantenendo l'ordine.
    public static func allocatedBytes(_ urls: [URL]) async -> [Int64?] {
        await withTaskGroup(of: (Int, Int64?).self) { group in
            for (i, url) in urls.enumerated() {
                group.addTask { (i, allocatedBytes(url)) }
            }
            var out = [Int64?](repeating: nil, count: urls.count)
            for await (i, size) in group { out[i] = size }
            return out
        }
    }

    static func allocatedBlocks(_ path: String) -> Int64? {
        guard FileStat.lstat(path) != nil else { return nil }

        struct Inode: Hashable { let dev: Int32; let ino: UInt64 }
        var seen = Set<Inode>()
        var total: Int64 = 0
        var rootReadable = true

        let cPath = strdup(path)
        defer { free(cPath) }
        var argv: [UnsafeMutablePointer<CChar>?] = [cPath, nil]
        guard let fts = fts_open(&argv, FTS_PHYSICAL | FTS_NOCHDIR, nil) else { return nil }
        defer { fts_close(fts) }

        while let entry = fts_read(fts) {
            let e = entry.pointee
            switch Int32(e.fts_info) {
            case FTS_D, FTS_DC:
                continue
            case FTS_DP:
                total += Int64(e.fts_statp.pointee.st_blocks)
            case FTS_DNR, FTS_ERR, FTS_NS:
                if e.fts_level == FTS_ROOTLEVEL { rootReadable = false }
            default:
                let st = e.fts_statp.pointee
                if st.st_mode & S_IFMT != S_IFDIR, st.st_nlink > 1 {
                    guard seen.insert(Inode(dev: st.st_dev, ino: st.st_ino)).inserted else { continue }
                }
                total += Int64(st.st_blocks)
            }
        }
        return rootReadable ? total : nil
    }
}
