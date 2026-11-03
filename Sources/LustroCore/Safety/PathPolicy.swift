import Foundation

/// Decide se un percorso sta dentro le radici consentite di una categoria (§5.2).
/// In M1 serve solo a filtrare ciò che le scansioni restituiscono; in M3 la userà anche `SafetyGuard`.
public struct PathPolicy: Sendable {
    public let home: URL
    public let excluded: [URL]

    public init(home: URL = Paths.home, excluded: [URL] = []) {
        self.home = home
        self.excluded = excluded
    }

    /// Lista nera assoluta: mai toccata, anche se finisse in un elenco per errore.
    public var blacklist: [String] {
        let h = Self.normalize(home)
        return ["/System", "/usr", "/bin", "/sbin", "/Library/Apple",
                h + "/Library/Mobile Documents", h + "/Library/Keychains", h + "/Library/Mail",
                h + "/Library/Messages", h + "/Documents", h + "/Desktop"]
    }

    static let mediaLibraryExtensions = ["photoslibrary", "musiclibrary"]

    public static func normalize(_ url: URL) -> String {
        url.standardizedFileURL.resolvingSymlinksInPath().path
    }

    static func isInside(_ path: String, _ root: String) -> Bool {
        path == root || path.hasPrefix(root.hasSuffix("/") ? root : root + "/")
    }

    /// Le cartelle escluse dall'utente vincono su tutto.
    public func isExcluded(_ url: URL) -> Bool {
        let p = Self.normalize(url)
        return excluded.contains { Self.isInside(p, Self.normalize($0)) }
    }

    /// Vero se su questo percorso l'app non deve mai agire.
    public func isBlacklisted(_ url: URL) -> Bool {
        let p = Self.normalize(url)
        if p == Self.normalize(home) || p == "/" { return true }
        if blacklist.contains(where: { Self.isInside(p, $0) }) { return true }
        return p.split(separator: "/").contains { comp in
            Self.mediaLibraryExtensions.contains((String(comp) as NSString).pathExtension.lowercased())
        }
    }

    /// Vero se il percorso è dentro una delle radici e non è escluso dall'utente.
    public func allows(_ url: URL, roots: [URL]) -> Bool {
        if isExcluded(url) { return false }
        let p = Self.normalize(url)
        return roots.contains { Self.isInside(p, Self.normalize($0)) }
    }
}
