import AppKit
import LustroCore
import SwiftUI

struct OverviewView: View {
    @Environment(AppModel.self) private var model
    @Binding var selection: SidebarItem?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                header

                if !model.hasFullDiskAccess {
                    HStack(spacing: 12) {
                        Image(systemName: "lock.shield").font(.title2).foregroundStyle(.orange)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Serve l'Accesso completo al disco").font(.headline)
                            Text("Senza, Lustro non può leggere alcune cartelle (backup dell'iPhone, Cestino, Time Machine, alcune cache) e le mostra come «non leggibile». Attivalo per Lustro e torna qui: l'analisi riparte da sola.")
                                .font(.callout).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button("Apri Impostazioni") { NSWorkspace.shared.open(Permissions.fullDiskAccessSettings) }
                    }
                    .padding(14)
                    .background(.orange.opacity(0.1), in: .rect(cornerRadius: 10))
                }

                Label(model.settings.dryRun
                      ? "Modalità prova attiva. Lustro ti mostra cosa farebbe, senza spostare né cancellare nulla."
                      : "Modalità reale. Nella pulizia guidata le voci che si ricreano vanno davvero nel Cestino o si puliscono con i comandi ufficiali.",
                      systemImage: model.settings.dryRun ? "eye" : "exclamationmark.triangle")
                    .font(.callout)
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background((model.settings.dryRun ? Color.blue : Color.orange).opacity(0.1), in: .rect(cornerRadius: 10))

                if let report = model.report {
                    // Il totale si ricalcola solo a fine analisi completa: fino ad allora è attenuato.
                    summary(report).loading(model.isScanningAll, label: model.progress)
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 260), spacing: 14)], spacing: 14) {
                        ForEach(report.categories) { c in
                            Button { selection = .category(c.id) } label: {
                                CategoryCard(category: c).loading(model.isLoading(.category(c.id)), label: nil)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    TimeMachineSummary(status: report.timeMachine).loading(model.isLoading(.timeMachine), label: nil)
                    TrashCard()
                } else if model.isScanning {
                    ProgressView("Prima analisi in corso…").frame(maxWidth: .infinity).padding(40)
                }
            }
            .padding(24)
        }
        .navigationTitle("Panoramica")
    }

    private var header: some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text("Panoramica").font(.largeTitle.bold())
                if let date = model.report?.date {
                    Text("Ultima analisi: \(date.formatted(.relative(presentation: .named)))")
                        .foregroundStyle(.secondary)
                }
            }
            Spacer()
            Button {
                if model.guided == nil { model.startGuided() }
                selection = .guided
            } label: {
                Label(model.guided == nil ? "Avvia pulizia guidata" : "Riprendi pulizia guidata", systemImage: "wand.and.sparkles")
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .disabled(model.report == nil || model.isScanning)
        }
    }

    private func summary(_ report: ScanReport) -> some View {
        HStack(alignment: .top, spacing: 32) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Puoi liberare circa").foregroundStyle(.secondary)
                Text(ByteFormat.string(report.recoverableBytes))
                    .font(.system(size: 44, weight: .bold).monospacedDigit())
                Text("solo da cose che si ricreano o che non usi più")
                    .font(.callout).foregroundStyle(.secondary)
            }
            if let disk = report.disk {
                DiskBar(disk: disk, recoverable: report.recoverableBytes)
            }
        }
        .padding(20)
        .background(.background.secondary, in: .rect(cornerRadius: 14))
    }
}

struct DiskBar: View {
    let disk: DiskInfo
    let recoverable: Int64

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Macintosh HD").font(.headline)
                Spacer()
                Text("\(ByteFormat.string(disk.freeBytes)) liberi su \(ByteFormat.string(disk.totalBytes))")
                    .foregroundStyle(.secondary)
            }
            GeometryReader { geo in
                let total = max(Double(disk.totalBytes), 1)
                let rec = min(Double(recoverable), Double(disk.usedBytes))
                let used = Double(disk.usedBytes) - rec
                HStack(spacing: 2) {
                    Rectangle().fill(.gray.opacity(0.6)).frame(width: geo.size.width * used / total)
                    Rectangle().fill(.orange).frame(width: geo.size.width * rec / total)
                    Rectangle().fill(.green.opacity(0.5))
                }
                .clipShape(.rect(cornerRadius: 5))
            }
            .frame(height: 14)
            HStack(spacing: 16) {
                legend(.gray.opacity(0.6), "Usato")
                legend(.orange, "Recuperabile · \(ByteFormat.string(recoverable))")
                legend(.green.opacity(0.5), "Libero · \(ByteFormat.string(disk.freeBytes))")
            }
            .font(.caption)
        }
        .frame(maxWidth: .infinity)
    }

    private func legend(_ color: Color, _ text: String) -> some View {
        HStack(spacing: 5) {
            RoundedRectangle(cornerRadius: 2).fill(color).frame(width: 10, height: 10)
            Text(text).foregroundStyle(.secondary)
        }
    }
}

struct CategoryCard: View {
    let category: CategoryResult

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Image(systemName: CategoryStyle.icon(category.id)).font(.title2).foregroundStyle(.tint)
                Spacer()
                StatusBadge(category: category)
            }
            Text(category.title).font(.headline)
            Text(category.summary).font(.callout).foregroundStyle(.secondary).lineLimit(2)
            Spacer(minLength: 0)
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(ByteFormat.string(category.displayBytes)).font(.title2.bold().monospacedDigit())
                if category.informational {
                    Text("non conteggiato").font(.caption).foregroundStyle(.secondary)
                }
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, minHeight: 150, alignment: .leading)
        .background(.background.secondary, in: .rect(cornerRadius: 12))
        .contentShape(.rect)
    }
}

struct StatusBadge: View {
    let category: CategoryResult

    var body: some View {
        let (text, color): (String, Color) = switch category.status {
        case .ok: ("In ordine", .green)
        case .above: ("Sopra soglia", .orange)
        case .farAbove: ("Molto sopra soglia", .red)
        case .attention:
            ("\(category.items.filter { $0.safety == .probablyUnused }.count) da verificare", .orange)
        case .info: ("Solo elenco", .secondary)
        }
        Text(text)
            .font(.caption.weight(.semibold))
            .padding(.horizontal, 8).padding(.vertical, 3)
            .background(color.opacity(0.15), in: .capsule)
            .foregroundStyle(color)
    }
}

struct TimeMachineSummary: View {
    @Environment(AppModel.self) private var model
    let status: TimeMachineStatus

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "clock.arrow.circlepath").font(.title2).foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 2) {
                Text("Backup di Time Machine").font(.headline)
                Text(BackupText.status(model.backupStatus, requiredDays: model.settings.requiredBackupDays))
                    .font(.callout).foregroundStyle(model.backupStatus.allowsNonRegenerable ? Color.secondary : Color.orange)
                Text(BackupText.purpose + " · \(status.snapshots.count) snapshot locali, che macOS elimina da solo quando serve spazio.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
        }
        .padding(16)
        .background(.background.secondary, in: .rect(cornerRadius: 12))
    }
}

struct TrashCard: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "trash").font(.title2).foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 2) {
                Text("Cestino").font(.headline)
                Text("Quello che Lustro sposta finisce qui e si può recuperare. Svuotarlo è definitivo.")
                    .font(.callout).foregroundStyle(.secondary)
            }
            Spacer()
            Button("Svuota il Cestino…") { model.showEmptyTrash = true }
        }
        .padding(16)
        .background(.background.secondary, in: .rect(cornerRadius: 12))
    }
}

enum BackupText {
    static let purpose = "Serve per sicurezza: residui e file tuoi si toccano solo se c'è un backup recente"

    static func status(_ status: BackupStatus, requiredDays: Int) -> String {
        switch status {
        case .recent(let d):
            "Ultimo backup \(d.formatted(.relative(presentation: .named))): residui e file tuoi sbloccati"
        case .tooOld(let d):
            "Ultimo backup \(d.formatted(.relative(presentation: .named))), più vecchio di \(requiredDays) giorni: residui e file tuoi bloccati"
        case .unknown:
            "Nessun backup trovato: residui e file tuoi bloccati, le cache si puliscono comunque"
        }
    }
}
