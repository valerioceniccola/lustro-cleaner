import Foundation

/// Quando tocca il controllo automatico: ogni giorno all'ora scelta (default le 4 di notte),
/// oppure una volta a settimana se c'è un giorno (`weekday`).
public struct ScheduleRule: Sendable, Equatable {
    public let weekday: Int?
    public let hour: Int

    public init(weekday: Int? = nil, hour: Int) {
        self.weekday = weekday
        self.hour = hour
    }

    /// Il primo appuntamento dopo `date`.
    public func next(after date: Date, calendar: Calendar = .current) -> Date {
        calendar.nextDate(after: date, matching: DateComponents(hour: hour, minute: 0, weekday: weekday),
                          matchingPolicy: .nextTime) ?? date.addingTimeInterval(weekday == nil ? 86400 : 7 * 86400)
    }

    /// È ora? Se il Mac era spento all'appuntamento, il controllo parte alla prima occasione dopo.
    /// Al primo avvio (`lastRun` assente) si aspetta il prossimo appuntamento.
    public func isDue(now: Date, lastRun: Date?, firstSeen: Date, calendar: Calendar = .current) -> Bool {
        now >= next(after: lastRun ?? firstSeen, calendar: calendar)
    }
}

/// Una notifica da mostrare dopo un'analisi automatica.
public struct Notice: Sendable, Equatable {
    public let id: String
    public let title: String
    public let body: String
    /// La categoria da aprire con «Apri» (`lustro://category/<id>`).
    public let categoryID: String?

    public init(id: String, title: String, body: String, categoryID: String?) {
        self.id = id
        self.title = title
        self.body = body
        self.categoryID = categoryID
    }
}

/// Decide quali notifiche mandare confrontando la nuova analisi con la precedente (§6, M5).
public enum NotificationPlanner {
    public static func notices(previous: ScanReport?, current: ScanReport, settings: ScanSettings,
                               lastMonthlySummary: Date?, now: Date = Date(), calendar: Calendar = .current) -> [Notice] {
        var out: [Notice] = []

        // Categorie sopra soglia, solo quando la situazione peggiora: l'analisi è quotidiana, e ripetere
        // ogni mattina lo stesso avviso lo renderebbe inutile. Finché resta sopra, c'è il puntino nella barra dei menu.
        func rank(_ s: CategoryResult.Status?) -> Int { s == .farAbove ? 2 : s == .above ? 1 : 0 }
        let above = current.categories.filter { rank($0.status) > 0 }
        for c in above where previous == nil || rank(c.status) > rank(previous?.category(c.id)?.status) {
            out.append(Notice(id: "above.\(c.id)", title: "\(c.title): \(ByteFormat.string(c.totalBytes))",
                              body: c.status == .farAbove ? "Molto sopra soglia. \(c.summary)." : "Sopra soglia. \(c.summary).",
                              categoryID: c.id))
        }
        let wasAbove = previous?.categories.contains { rank($0.status) > 0 } ?? true
        if above.isEmpty && wasAbove && !settings.notifyOnlyAboveThreshold {
            out.append(Notice(id: "ok", title: "Tutto in ordine",
                              body: "Nessuna categoria sopra soglia.", categoryID: nil))
        }

        // Ogni nuovo residuo trovato.
        let before = Set(previous?.category("leftovers")?.items.map(\.key) ?? [])
        if previous != nil {
            let new = current.category("leftovers")?.items.filter { !before.contains($0.key) } ?? []
            if !new.isEmpty {
                let names = new.prefix(3).map(\.title).joined(separator: ", ")
                out.append(Notice(id: "leftovers.new",
                                  title: new.count == 1 ? "Nuovo residuo di app" : "\(new.count) nuovi residui di app",
                                  body: names + (new.count > 3 ? "…" : ""), categoryID: "leftovers"))
            }
        }

        // File dimenticati: riepilogo una volta al mese, senza soglia.
        if let forgotten = current.category("forgottenFiles"), !forgotten.items.isEmpty {
            let sameMonth = lastMonthlySummary.map { calendar.isDate($0, equalTo: now, toGranularity: .month) } ?? false
            if !sameMonth {
                out.append(Notice(id: "forgotten.monthly", title: "File dimenticati: riepilogo del mese",
                                  body: "\(forgotten.summary.prefix(1).uppercased() + forgotten.summary.dropFirst()), \(ByteFormat.string(forgotten.displayBytes)).",
                                  categoryID: "forgottenFiles"))
            }
        }
        return out
    }
}
