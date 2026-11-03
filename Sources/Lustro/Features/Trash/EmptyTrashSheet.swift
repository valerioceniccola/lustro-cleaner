import AppKit
import LustroCore
import SwiftUI

/// «Svuota il Cestino…»: l'unica azione definitiva. Mostra cosa c'è, chi lo usa, e chiede conferma.
struct EmptyTrashSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    @State private var items: [TrashEmptier.Item]?
    @State private var forceInUse = false
    @State private var isEmptying = false
    @State private var results: [LogEntry]?
    @State private var finderError: String?

    private var emptier: TrashEmptier { TrashEmptier() }
    private var dryRun: Bool { model.settings.dryRun }
    private var total: Int64 { items?.reduce(0) { $0 + $1.bytes } ?? 0 }
    private var inUse: [TrashEmptier.Item] { items?.filter(\.isInUse) ?? [] }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 12) {
                Image(systemName: "trash").font(.largeTitle).foregroundStyle(.secondary)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Svuota il Cestino").font(.title2.bold())
                    Text("Il Cestino della home e quelli dei dischi esterni collegati, come fa il Finder.")
                        .font(.callout).foregroundStyle(.secondary)
                }
            }

            if let results {
                resultView(results)
            } else if let items {
                if items.isEmpty {
                    Text("Il Cestino è già vuoto.").foregroundStyle(.secondary)
                } else {
                    content(items)
                }
            } else {
                HStack { ProgressView().controlSize(.small); Text("Guardo cosa c'è nel Cestino e chi lo sta usando…") }
                    .foregroundStyle(.secondary)
            }

            Spacer(minLength: 0)
            HStack {
                Button("Apri il Cestino") {
                    NSWorkspace.shared.open(URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent(".Trash"))
                }
                Spacer()
                if results != nil {
                    Button("Fine") { dismiss() }.keyboardShortcut(.defaultAction)
                } else {
                    Button("Annulla", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                    Button(dryRun ? "Svuota il Cestino (prova)" : "Svuota il Cestino", role: .destructive, action: empty)
                        .disabled(items?.isEmpty != false || isEmptying)
                }
            }
        }
        .padding(24)
        .frame(width: 560, height: 520)
        .task {
            let emptier = emptier
            items = await Task.detached { emptier.contents() }.value
        }
    }

    @ViewBuilder private func content(_ items: [TrashEmptier.Item]) -> some View {
        Text("\(items.count) elementi · \(ByteFormat.string(total))").font(.title3.bold().monospacedDigit())

        Label {
            Text(dryRun
                 ? "**Modalità prova:** non viene eliminato nulla, Lustro scrive solo nel Registro cosa farebbe."
                 : "**È definitivo:** dopo lo svuotamento gli elementi non si possono più recuperare.")
        } icon: { Image(systemName: dryRun ? "info.circle" : "exclamationmark.triangle.fill") }
            .font(.callout)
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background((dryRun ? Color.blue : Color.red).opacity(0.1), in: .rect(cornerRadius: 8))

        if !inUse.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                Text("In uso da un'app (il Finder li salterebbe)").font(.headline)
                ForEach(inUse) { item in
                    HStack {
                        Text(item.url.lastPathComponent).lineLimit(1).truncationMode(.middle)
                        Spacer()
                        Text(item.usedBy.joined(separator: ", ")).foregroundStyle(.orange)
                    }
                    .font(.callout)
                }
                Toggle("Elimina anche questi e sblocca i file bloccati", isOn: $forceInUse)
                    .toggleStyle(.checkbox)
                Text("Se lasci spento, restano nel Cestino. Se lo accendi, l'app che li usa potrebbe mostrare un errore: meglio chiuderla prima.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }

        VStack(alignment: .leading, spacing: 4) {
            Text("I più pesanti").font(.headline)
            ForEach(items.sorted { $0.bytes > $1.bytes }.prefix(6)) { item in
                HStack {
                    Text(item.url.lastPathComponent).lineLimit(1).truncationMode(.middle)
                    Spacer()
                    Text(ByteFormat.string(item.bytes)).monospacedDigit().foregroundStyle(.secondary)
                }
                .font(.callout)
            }
        }

        if isEmptying {
            HStack { ProgressView().controlSize(.small); Text("Svuoto…") }.foregroundStyle(.secondary)
        }
    }

    @ViewBuilder private func resultView(_ results: [LogEntry]) -> some View {
        let ok = results.filter(\.isOK)
        let skipped = results.count - ok.count
        VStack(alignment: .leading, spacing: 8) {
            Label(dryRun ? "Prova completata" : "Cestino svuotato", systemImage: "checkmark.circle.fill")
                .font(.title3.bold()).foregroundStyle(.green)
            Text("\(ok.count) elementi, \(ByteFormat.string(ok.reduce(0) { $0 + $1.bytes }))\(dryRun ? " (prova)" : " eliminati")")
            if skipped > 0 {
                Text("\(skipped) rimasti nel Cestino:").foregroundStyle(.orange)
                ForEach(results.filter { !$0.isOK }.prefix(6)) { e in
                    Text("\((e.item as NSString).lastPathComponent): \(e.result)").font(.caption).foregroundStyle(.secondary)
                }
            }
            if !dryRun && skipped > 0 {
                VStack(alignment: .leading, spacing: 6) {
                    Text("macOS protegge alcuni elementi (dati di altre app, app dell'App Store): Lustro non li può eliminare, il Finder sì. La prima volta macOS ti chiede di permettere a Lustro di usare il Finder.")
                        .font(.caption).foregroundStyle(.secondary)
                    Button("Fai svuotare al Finder") { emptyWithFinder(results) }
                        .disabled(isEmptying)
                    if let finderError { Text(finderError).font(.caption).foregroundStyle(.orange) }
                }
                .padding(.top, 4)
            }
            if !dryRun {
                Text("Lo spazio torna libero subito o entro poco: macOS può tenerlo negli snapshot di Time Machine per circa 24 ore.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    /// Il Finder svuota tutto ciò che è rimasto; poi si registra cosa è sparito davvero.
    private func emptyWithFinder(_ previous: [LogEntry]) {
        let leftover = (items ?? []).filter { item in previous.contains { $0.item == item.url.path && !$0.isOK } }
        isEmptying = true
        finderError = TrashEmptier.emptyWithFinder()
        let after = emptier.entriesAfterFinder(leftover)
        try? model.log.append(after)
        model.logChanged()
        // Le righe rimaste vengono sostituite dall'esito del Finder.
        results = previous.filter(\.isOK) + after
        isEmptying = false
    }

    private func empty() {
        guard let items else { return }
        isEmptying = true
        let emptier = emptier, force = forceInUse, dryRun = dryRun, log = model.log
        Task {
            let entries = await Task.detached { emptier.empty(items, forceInUse: force, dryRun: dryRun) }.value
            try? log.append(entries)
            model.logChanged()
            results = entries
            isEmptying = false
        }
    }
}
