import Foundation

/// Regola del §1.7: per agire su voci non ricreabili serve un backup di Time Machine abbastanza recente.
public enum BackupStatus: Equatable, Sendable {
    case recent(Date)
    case tooOld(Date)
    case unknown

    public static func check(_ tm: TimeMachineStatus, maxAgeDays: Int, now: Date = Date()) -> BackupStatus {
        guard let last = tm.latestBackup else { return .unknown }
        return now.timeIntervalSince(last) <= TimeInterval(maxAgeDays * 86400) ? .recent(last) : .tooOld(last)
    }

    /// Le voci `regenerable` si possono pulire comunque; le altre solo con un backup recente.
    public var allowsNonRegenerable: Bool {
        if case .recent = self { return true }
        return false
    }
}

/// Verifica dopo una pulizia manuale (§5.5): la voce c'è ancora?
public enum ManualCheck {
    public enum Status: Equatable, Sendable { case present, removed }

    public static func status(_ item: CleanupItem) -> Status {
        guard let url = item.url else { return .present }
        return FileStat.lstat(url.path) == nil ? .removed : .present
    }
}
