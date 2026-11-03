import AppKit
import LustroCore
import SwiftUI
import UniformTypeIdentifiers

struct LogView: View {
    @Environment(AppModel.self) private var model
    @State private var entries: [LogEntry] = []
    @State private var confirmClear = false

    var body: some View {
        List {
            Section {
                HStack {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Registro").font(.largeTitle.bold())
                        Text("Ogni azione, con data, dimensione e risultato. Le righe «prova» sono state solo simulate.")
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button("Mostra nel Finder") { NSWorkspace.shared.activateFileViewerSelecting([model.log.url]) }
                        .disabled(entries.isEmpty)
                    Button("Esporta…", action: export).disabled(entries.isEmpty)
                    Button("Svuota il registro…", role: .destructive) { confirmClear = true }.disabled(entries.isEmpty)
                }
                .padding(.vertical, 6)
            }

            if entries.isEmpty {
                Text("Ancora nessuna azione. Le trovi qui dopo una pulizia guidata.").foregroundStyle(.secondary)
            } else {
                Section("\(entries.count) righe") {
                    ForEach(entries) { LogRow(entry: $0) }
                }
            }
        }
        .navigationTitle("Registro")
        .alert("Svuotare il registro?", isPresented: $confirmClear) {
            Button("Esporta prima…") { export() }
            Button("Svuota", role: .destructive) {
                try? model.log.clear()
                model.logChanged()
            }
            Button("Annulla", role: .cancel) {}
        } message: {
            Text("Le \(entries.count) righe vengono cancellate. Non tocca nessun file né il Cestino: solo la cronologia delle azioni.")
        }
        .task(id: model.logVersion) { entries = model.log.read() }
    }

    private func export() {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "lustro-registro.jsonl"
        panel.allowedContentTypes = [UTType(filenameExtension: "jsonl") ?? .json]
        guard panel.runModal() == .OK, let dest = panel.url else { return }
        try? FileManager.default.removeItem(at: dest)
        try? FileManager.default.copyItem(at: model.log.url, to: dest)
    }
}

private struct LogRow: View {
    let entry: LogEntry

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: icon).foregroundStyle(entry.isOK ? .green : .orange).frame(width: 18)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(Paths.short(entry.item)).fontWeight(.medium).lineLimit(1).truncationMode(.middle)
                    if entry.dryRun {
                        Text("prova").font(.caption2.weight(.semibold))
                            .padding(.horizontal, 5).padding(.vertical, 1)
                            .background(.blue.opacity(0.12), in: .capsule).foregroundStyle(.blue)
                    }
                }
                Text("\(actionText) · \(entry.category) · \(entry.date.formatted(date: .abbreviated, time: .shortened))")
                    .font(.caption).foregroundStyle(.secondary)
                if !entry.isOK { Text(entry.result).font(.caption).foregroundStyle(.orange) }
            }
            Spacer()
            Text(ByteFormat.string(entry.bytes)).monospacedDigit()
        }
        .padding(.vertical, 2)
    }

    private var icon: String {
        switch entry.action {
        case "manual": "person.crop.circle.badge.checkmark"
        case "emptyTrash": "trash.slash"
        case "officialCommand": "terminal"
        case "emptyFolderContents": "square.stack.3d.up"
        default: "trash"
        }
    }

    private var actionText: String {
        switch entry.action {
        case "moveToTrash": "Spostata nel Cestino"
        case "emptyFolderContents": "Cache svuotata"
        case "officialCommand": entry.command.map { "Comando `\($0)`" } ?? "Comando ufficiale"
        case "unloadAndTrash": "Servizio disattivato e nel Cestino"
        case "manual": "Tolta da te, verificata"
        case "emptyTrash": "Eliminata definitivamente dal Cestino"
        default: entry.action
        }
    }
}
