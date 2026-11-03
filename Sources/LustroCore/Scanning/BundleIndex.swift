import AppKit
import Foundation
import Security

/// Le app installate, per decidere se un file in Libreria appartiene ancora a qualcuno (§4.4).
/// Non si affida solo a Spotlight: legge le cartelle delle app, i bundle annidati (estensioni, helper,
/// login item), la firma (team e gruppi di app) e i processi in esecuzione.
public struct BundleIndex: Sendable {
    /// Bundle ID in minuscolo.
    public private(set) var bundleIDs: Set<String> = []
    /// Team ID degli sviluppatori, dalla firma.
    public private(set) var teamIDs: Set<String> = []
    /// Gruppi di app dichiarati nella firma (`com.apple.security.application-groups`), in minuscolo.
    public private(set) var appGroups: Set<String> = []
    /// Nomi normalizzati (solo lettere e cifre, minuscolo): nome dell'app, nome del bundle, eseguibile.
    public private(set) var names: Set<String> = []

    public init() {}

    public static var appFolders: [URL] {
        ["/Applications", "/System/Applications", "/Applications/Utilities", "/System/Applications/Utilities",
         "/System/Library/CoreServices"].map { URL(fileURLWithPath: $0) } + [Paths.inHome("Applications")]
    }

    public static func normalize(_ s: String) -> String {
        s.lowercased().filter { $0.isLetter || $0.isNumber }
    }

    /// Costruisce l'indice. Ci mette qualche secondo, quindi va chiamato fuori dal thread principale.
    public static func build(folders: [URL] = appFolders, useSpotlight: Bool = true, includeRunning: Bool = true) -> BundleIndex {
        var index = BundleIndex()
        var apps: [URL] = []
        for folder in folders { apps += findApps(in: folder, depth: 2) }
        if useSpotlight {
            apps += Spotlight.find("kMDItemContentType == 'com.apple.application-bundle'").map { URL(fileURLWithPath: $0) }
        }
        var seen = Set<String>()
        for app in apps where seen.insert(app.standardizedFileURL.path).inserted {
            index.add(app: app)
        }
        if includeRunning {
            for running in NSWorkspace.shared.runningApplications {
                if let id = running.bundleIdentifier { index.bundleIDs.insert(id.lowercased()) }
                if let name = running.localizedName { index.names.insert(normalize(name)) }
            }
        }
        return index
    }

    /// I `.app` dentro una cartella, scendendo in quelle normali ma non dentro i bundle.
    static func findApps(in folder: URL, depth: Int) -> [URL] {
        guard depth > 0, let names = try? FileManager.default.contentsOfDirectory(atPath: folder.path) else { return [] }
        var out: [URL] = []
        for name in names where !name.hasPrefix(".") {
            let url = folder.appendingPathComponent(name)
            if name.hasSuffix(".app") { out.append(url) }
            else if FileStat.lstat(url.path)?.isDirectory == true, !name.contains(".") {
                out += findApps(in: url, depth: depth - 1)
            }
        }
        return out
    }

    /// Aggiunge un'app con i suoi bundle annidati.
    mutating func add(app: URL) {
        addBundle(app)
        addSignature(app)
        // Estensioni, helper e login item stanno in poche cartelle note: si guarda solo lì, a profondità limitata,
        // così anche le app enormi (Xcode) si indicizzano in un attimo.
        let contents = app.appendingPathComponent("Contents")
        let places = ["PlugIns", "Library/LoginItems", "Library/LaunchServices", "Library/SystemExtensions",
                      "Helpers", "XPCServices", "Applications", "MacOS", "Frameworks"]
        for place in places {
            let root = contents.appendingPathComponent(place)
            guard let walker = FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil,
                                                              options: [.skipsHiddenFiles]) else { continue }
            for case let url as URL in walker {
                if walker.level > 3 { walker.skipDescendants(); continue }
                let ext = url.pathExtension
                if ["app", "appex", "xpc", "systemextension"].contains(ext) {
                    addBundle(url)
                } else if ["lproj", "dSYM", "nib", "storyboardc"].contains(ext) || url.lastPathComponent == "Resources" {
                    walker.skipDescendants()
                }
            }
        }
    }

    mutating func addBundle(_ url: URL) {
        guard let info = Plist.read(url.appendingPathComponent("Contents/Info.plist"))
                ?? Plist.read(url.appendingPathComponent("Info.plist")) else { return }
        if let id = info["CFBundleIdentifier"] as? String { bundleIDs.insert(id.lowercased()) }
        for key in ["CFBundleName", "CFBundleDisplayName", "CFBundleExecutable"] {
            if let name = info[key] as? String, !name.isEmpty { names.insert(Self.normalize(name)) }
        }
        names.insert(Self.normalize(url.deletingPathExtension().lastPathComponent))
    }

    mutating func addSignature(_ url: URL) {
        var code: SecStaticCode?
        guard SecStaticCodeCreateWithPath(url as CFURL, [], &code) == errSecSuccess, let code else { return }
        var info: CFDictionary?
        guard SecCodeCopySigningInformation(code, SecCSFlags(rawValue: kSecCSSigningInformation), &info) == errSecSuccess,
              let dict = info as? [String: Any] else { return }
        if let team = dict[kSecCodeInfoTeamIdentifier as String] as? String { teamIDs.insert(team) }
        if let entitlements = dict[kSecCodeInfoEntitlementsDict as String] as? [String: Any],
           let groups = entitlements["com.apple.security.application-groups"] as? [String] {
            appGroups.formUnion(groups.map { $0.lowercased() })
        }
    }

    // MARK: Domande

    /// L'ID appartiene a un'app installata: identico, è il «padre» (com.x.app per com.x.app.widget),
    /// oppure è il padre di un ID installato.
    public func knows(bundleID: String) -> Bool {
        let id = bundleID.lowercased()
        if bundleIDs.contains(id) { return true }
        let parent = (id as NSString).deletingPathExtension
        if parent.contains("."), bundleIDs.contains(parent) { return true }
        return bundleIDs.contains { $0.hasPrefix(id + ".") }
    }

    /// Stesso sviluppatore (prime due parti, es. `com.adobe`): l'app potrebbe essere stata rinominata o sostituita.
    public func knowsVendor(of bundleID: String) -> Bool {
        let parts = bundleID.lowercased().split(separator: ".")
        guard parts.count >= 2 else { return false }
        let vendor = parts.prefix(2).joined(separator: ".") + "."
        return bundleIDs.contains { $0.hasPrefix(vendor) }
    }

    /// Group Container: `group.com.x…` o `TEAMID.com.x…`.
    public func knows(groupContainer name: String) -> Bool {
        let lower = name.lowercased()
        if appGroups.contains(lower) { return true }
        if let team = name.split(separator: ".").first, teamIDs.contains(String(team)) { return true }
        let rest = lower.hasPrefix("group.") ? String(lower.dropFirst(6)) : lower.split(separator: ".").dropFirst().joined(separator: ".")
        return !rest.isEmpty && (knows(bundleID: rest) || knowsVendor(of: rest))
    }

    /// Per le cartelle con un nome qualsiasi (Application Support/<Nome>): nome dell'app o di uno sviluppatore noto.
    public func knows(name: String) -> Bool {
        let n = Self.normalize(name)
        guard !n.isEmpty else { return true }
        if names.contains(n) || bundleIDs.contains(name.lowercased()) || knows(bundleID: name) { return true }
        // Il nome di uno sviluppatore che compare negli ID installati (es. «Native Instruments» → com.native-instruments.*),
        // anche come inizio del nome («Plugin Alliance Installation Manager» → com.plugin-alliance.*).
        let tokens = bundleIDs.flatMap { $0.split(separator: ".").dropFirst().prefix(1).map { Self.normalize(String($0)) } }
        return tokens.contains { $0 == n || ($0.count >= 5 && n.hasPrefix($0)) }
    }
}
