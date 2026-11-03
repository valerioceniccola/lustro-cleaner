import AppKit
import LustroCore
import SwiftUI

struct CategoryDetailView: View {
    @Environment(AppModel.self) private var model
    let category: CategoryResult

    /// Si può pulire da qui se c'è almeno una voce su cui agire (non per le categorie solo informative).
    private var canClean: Bool {
        !category.informational && category.items.contains { !$0.excludedFromTotal && $0.action != .reportOnly }
    }

    var body: some View {
        VStack(spacing: 0) {
            list
            // Come negli step della pulizia guidata: l'azione principale in basso a destra.
            if canClean {
                Footer {
                    Text("Le voci si scelgono nel passo successivo, con le stesse regole della pulizia guidata.")
                        .font(.callout).foregroundStyle(.secondary)
                    Spacer()
                    Button {
                        model.startGuided(only: category.id)
                        model.pendingSelection = .guided
                    } label: {
                        Label("Pulisci questa categoria\(model.settings.dryRun ? " (prova)" : "")…", systemImage: "wand.and.sparkles")
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(model.isScanning)
                }
            }
        }
        .navigationTitle(category.title)
    }

    private var list: some View {
        List {
            Section {
                VStack(alignment: .leading, spacing: 6) {
                    HStack(alignment: .firstTextBaseline) {
                        Text(category.title).font(.largeTitle.bold())
                        Spacer()
                        Text(ByteFormat.string(category.displayBytes)).font(.title.bold().monospacedDigit())
                    }
                    HStack {
                        Text(category.summary).foregroundStyle(.secondary)
                        Text("· analizzata \(category.scannedAt.formatted(.relative(presentation: .named)))")
                            .foregroundStyle(.tertiary)
                        Spacer()
                        StatusBadge(category: category)
                    }
                    CategoryInfoLine(categoryID: category.id)
                    ForEach(category.notes, id: \.self) { note in
                        Label(note, systemImage: "info.circle").font(.callout).foregroundStyle(.secondary)
                    }
                }
                .padding(.vertical, 6)
            }

            ForEach(category.groups) { group in
                if !group.items.isEmpty || !group.protected.isEmpty {
                    Section {
                        ForEach(group.items) { ItemRow(item: $0) }
                        ForEach(group.protected) { ItemRow(item: $0, isProtected: true) }
                    } header: {
                        GroupHeader(group: group, showTitle: category.groups.count > 1)
                    }
                }
            }

            if category.items.isEmpty && category.groups.allSatisfy(\.protected.isEmpty) {
                Text("Niente da segnalare.").foregroundStyle(.secondary)
            }
        }
    }
}

private struct GroupHeader: View {
    let group: ItemGroup
    let showTitle: Bool

    var body: some View {
        HStack {
            if showTitle { Text(group.title) }
            if let subtitle = group.subtitle {
                Text(subtitle).foregroundStyle(.orange)
            } else if let t = group.threshold, group.totalBytes >= t {
                Text("Sopra soglia di \(ByteFormat.string(t))").foregroundStyle(.orange)
            }
            Spacer()
            if group.totalBytes > 0 { Text(ByteFormat.string(group.totalBytes)).monospacedDigit() }
        }
    }
}

struct ItemRow: View {
    @Environment(AppModel.self) private var model
    let item: CleanupItem
    var isProtected = false

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            Image(systemName: isProtected ? "lock.fill" : icon)
                .foregroundStyle(isProtected ? .secondary : safetyColor)
                .frame(width: 18)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(item.title).fontWeight(.medium)
                    if item.preselected {
                        Text("preselezionata").font(.caption2).foregroundStyle(.green)
                    }
                    if item.confidence == .uncertain {
                        Text("incerta").font(.caption2).foregroundStyle(.orange)
                    }
                }
                Text(item.detail).font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                if let line = subtitle {
                    Text(line).font(.caption).foregroundStyle(.secondary)
                }
            }
            Spacer()
            Text(ByteFormat.string(item.sizeBytes))
                .font(.body.monospacedDigit())
                .foregroundStyle(item.excludedFromTotal ? .secondary : .primary)
            if item.categoryID == "leftovers" && !isProtected {
                Button("Tieni") { model.keep(item) }
                    .controlSize(.small)
                    .help("Non proporla più: la ritrovi in Impostazioni → Voci tenute")
            }
            if let command = item.action.commandLine {
                Button {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(command, forType: .string)
                } label: { Image(systemName: "doc.on.doc") }
                .help("Copia comando: \(command)")
                .buttonStyle(.borderless)
            }
            if item.kind == "app", let url = item.url, let appCleaner = AppCleaner.url {
                Button {
                    // AppCleaner mostra l'app e i file collegati e chiede conferma: Lustro non cancella nulla.
                    NSWorkspace.shared.open([url], withApplicationAt: appCleaner, configuration: NSWorkspace.OpenConfiguration())
                } label: { Image(systemName: "trash.slash") }
                .help("Apri in AppCleaner")
                .buttonStyle(.borderless)
            }
            Button {
                if let url = item.url { NSWorkspace.shared.activateFileViewerSelecting([url]) }
            } label: { Image(systemName: "magnifyingglass") }
            .help("Mostra nel Finder")
            .buttonStyle(.borderless)
            .disabled(item.url == nil)
        }
        .opacity(isProtected ? 0.7 : 1)
        .padding(.vertical, 2)
    }

    private var subtitle: String? {
        var parts: [String] = []
        if !isProtected { parts.append(actionLabel(item)) }
        if let age = item.ageDays(now: Date()) { parts.append("fermo da \(age) giorni") }
        if let note = item.note { parts.append(note) }
        if item.requiresAdmin { parts.append("macOS ti chiederà la password") }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    private var icon: String {
        switch item.safety {
        case .regenerable: "arrow.triangle.2.circlepath"
        case .probablyUnused: "questionmark.circle"
        case .userOwned: "person.crop.circle"
        }
    }

    private var safetyColor: Color {
        switch item.safety {
        case .regenerable: .green
        case .probablyUnused: .orange
        case .userOwned: .blue
        }
    }
}

enum AppCleaner {
    static var url: URL? {
        NSWorkspace.shared.urlForApplication(withBundleIdentifier: UnusedAppsCategory.appCleanerBundleID)
    }
}
