import Foundation

/// Time Machine — solo informativa. Serve alla regola del backup (§1.7).
public struct TimeMachineStatus: Codable, Sendable {
    public struct Snapshot: Codable, Sendable {
        public let name: String
        public let date: Date?
    }

    public let latestBackup: Date?
    public let snapshots: [Snapshot]

    /// Data dal nome `…/2026-11-03-141000` o `com.apple.TimeMachine.2026-11-01-041327.local`.
    static func date(fromName name: String) -> Date? {
        guard let match = name.firstMatch(of: /(\d{4}-\d{2}-\d{2}-\d{6})/) else { return nil }
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd-HHmmss"
        return f.date(from: String(match.1))
    }

    public static func read() -> TimeMachineStatus {
        let tmutil = URL(fileURLWithPath: "/usr/bin/tmutil")

        var latest: Date?
        if let out = Shell.run(tmutil, ["latestbackup"]), out.status == 0 {
            latest = date(fromName: out.stdout.trimmingCharacters(in: .whitespacesAndNewlines))
        }
        // Disco di backup non collegato: la data dell'ultimo backup è nelle preferenze di Time Machine.
        if latest == nil, let prefs = Plist.read(URL(fileURLWithPath: "/Library/Preferences/com.apple.TimeMachine.plist")),
           let destinations = prefs["Destinations"] as? [[String: Any]] {
            latest = destinations.compactMap { ($0["SnapshotDates"] as? [Date])?.max() }.max()
        }

        var snapshots: [Snapshot] = []
        if let out = Shell.run(tmutil, ["listlocalsnapshots", "/"]) {
            snapshots = out.stdout.split(separator: "\n").map(String.init)
                .filter { $0.contains("com.apple") }
                .map { Snapshot(name: $0, date: date(fromName: $0)) }
        }
        return TimeMachineStatus(latestBackup: latest, snapshots: snapshots)
    }
}
