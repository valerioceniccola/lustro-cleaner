import AppKit
import LustroCore
import SwiftUI

struct GuidedView: View {
    @Environment(AppModel.self) private var model
    @Binding var selection: SidebarItem?

    var body: some View {
        if let session = model.guided, let report = model.report {
            VStack(spacing: 0) {
                Stepper(session: session, report: report)
                Divider()
                switch session.current {
                case .safety:
                    SafetyStep(session: session, report: report, selection: $selection)
                case .category(let id):
                    if let category = report.category(id) {
                        CategoryStep(session: session, category: category)
                            .id(id)
                            .loading(model.isLoading(.category(id)) || session.isWorking,
                                     label: session.workProgress ?? "Verifico di nuovo…")
                    }
                case .summary:
                    SummaryStep(session: session, report: report, selection: $selection)
                }
            }
            .navigationTitle(session.singleCategory.flatMap { report.category($0)?.title }.map { "Pulizia: \($0)" } ?? "Pulizia guidata")
            .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didTerminateApplicationNotification)) { _ in
                session.refreshRunningApps()
            }
            .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didLaunchApplicationNotification)) { _ in
                session.refreshRunningApps()
            }
        } else if model.report == nil {
            ProgressView("Prima serve un'analisi…").frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            VStack(spacing: 14) {
                Image(systemName: "wand.and.sparkles").font(.system(size: 40)).foregroundStyle(.tint)
                Text("Pulizia guidata").font(.title.bold())
                Text("Ti accompagna categoria per categoria, con solo le voci sicure già selezionate.")
                    .foregroundStyle(.secondary)
                Button("Avvia pulizia guidata") { model.startGuided() }.buttonStyle(.borderedProminent).controlSize(.large)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}

// MARK: - Stepper

private struct Stepper: View {
    let session: GuidedSession
    let report: ScanReport

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(Array(session.steps.enumerated()), id: \.offset) { i, step in
                    let isCurrent = i == session.index
                    let isPast = i < session.index
                    Button { if isPast { session.index = i } } label: {
                        HStack(spacing: 5) {
                            if isPast { Image(systemName: "checkmark").font(.caption2.bold()) } else { Text("\(i)") }
                            Text(title(step))
                        }
                        .font(.caption.weight(isCurrent ? .semibold : .regular))
                        .padding(.horizontal, 10).padding(.vertical, 5)
                        .background(isCurrent ? Color.accentColor : isPast ? Color.green.opacity(0.15) : Color.secondary.opacity(0.1),
                                    in: .capsule)
                        .foregroundStyle(isCurrent ? Color.white : isPast ? Color.green : Color.secondary)
                    }
                    .buttonStyle(.plain)
                    .disabled(!isPast)
                }
            }
            .padding(.horizontal, 24).padding(.vertical, 14)
        }
    }

    private func title(_ step: GuidedStep) -> String {
        switch step {
        case .safety: "Sicurezza"
        case .summary: "Riepilogo"
        case .category(let id): GuidedTexts.shortTitle(id, fallback: report.category(id)?.title ?? id)
        }
    }
}

enum GuidedTexts {
    static func shortTitle(_ id: String, fallback: String) -> String {
        switch id {
        case "dormantProjects": "Progetti"
        case "leftovers": "Residui"
        default: fallback
        }
    }

    static func primaryVerb(_ id: String) -> String {
        switch id {
        case "packageManagers": "Esegui i comandi"
        case "appCaches": "Svuota le cache"
        default: "Sposta nel Cestino"
        }
    }
}

// MARK: - Step 0 · Sicurezza

private struct SafetyStep: View {
    @Environment(AppModel.self) private var model
    let session: GuidedSession
    let report: ScanReport
    @Binding var selection: SidebarItem?

    private var backup: BackupStatus { model.backupStatus }

    /// Le app la cui cache è nella pulizia, con il peso di quello che si pulirebbe.
    private var apps: [(bundleID: String, name: String, bytes: Int64)] {
        let items = report.category("appCaches")?.items.filter { !$0.excludedFromTotal } ?? []
        let byApp = Dictionary(grouping: items.filter { $0.requiresClosedApp != nil }, by: { $0.requiresClosedApp! })
        return byApp.map { ($0.key, GuidedSession.appName($0.key), $0.value.reduce(0) { $0 + $1.sizeBytes }) }
            .sorted { $0.bytes > $1.bytes }
    }

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Prima di iniziare").font(.title2.bold())
                        Text("Lustro controlla che ci sia un backup recente e che le app di cui pulirà la cache siano chiuse. Se qualcosa non va, le voci interessate vengono saltate.")
                            .foregroundStyle(.secondary)
                    }

                    GroupBox {
                        VStack(spacing: 0) {
                            CheckRow(state: backupState, title: "Backup di Time Machine recente", detail: backupDetail,
                                     trailing: backup.allowsNonRegenerable ? "Puoi procedere" : "Residui e file tuoi bloccati")
                            Divider().padding(.vertical, 8)
                            CheckRow(state: model.hasFullDiskAccess ? .ok : .warning, title: "Accesso completo al disco",
                                     detail: model.hasFullDiskAccess
                                        ? "Concesso: Lustro vede Container, backup e Cestino"
                                        : "Mancante: alcune voci non sono leggibili") {
                                if !model.hasFullDiskAccess {
                                    Button("Apri Impostazioni") { NSWorkspace.shared.open(Permissions.fullDiskAccessSettings) }
                                }
                            }
                        }
                        .padding(6)
                    }

                    if !apps.isEmpty {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("App da chiudere prima di pulirne la cache").font(.headline)
                            GroupBox {
                                VStack(spacing: 0) {
                                    ForEach(Array(apps.enumerated()), id: \.element.bundleID) { i, app in
                                        if i > 0 { Divider().padding(.vertical, 8) }
                                        let open = session.runningBundleIDs.contains(app.bundleID)
                                        CheckRow(state: open ? .warning : .ok, title: app.name,
                                                 detail: open ? "Aperta · cache \(ByteFormat.string(app.bytes)). Se resta aperta, viene saltata"
                                                              : "Chiusa") {
                                            if open {
                                                Button("Chiudi \(app.name)") {
                                                    // Chiusura normale: l'app può chiedere di salvare. Mai forceTerminate.
                                                    NSRunningApplication.runningApplications(withBundleIdentifier: app.bundleID)
                                                        .forEach { $0.terminate() }
                                                }
                                            }
                                        }
                                    }
                                }
                                .padding(6)
                            }
                        }
                    }

                    ModeBanner(dryRun: session.dryRun)
                }
                .padding(28)
                .frame(maxWidth: 820, alignment: .leading)
                .frame(maxWidth: .infinity)
            }
            Footer {
                Button("Annulla") { model.endGuided(rescan: false) }
                Spacer()
                Text(session.singleCategory == nil
                     ? "\(session.categorySteps.count) step: in ognuno scegli tu cosa pulire"
                     : "Poi scegli le voci da pulire")
                    .font(.callout).foregroundStyle(.secondary)
                Button("Inizia") { session.next() }.buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
            }
        }
    }

    private var backupState: CheckRow<EmptyView>.State {
        switch backup {
        case .recent: .ok
        case .tooOld, .unknown: .warning
        }
    }

    private var backupDetail: String {
        switch backup {
        case .recent(let d): "Ultimo backup \(d.formatted(.relative(presentation: .named)))"
        case .tooOld(let d): "Ultimo backup \(d.formatted(.relative(presentation: .named))): serve più recente di \(model.settings.requiredBackupDays) giorni"
        case .unknown: "Nessun backup trovato (disco non collegato o permesso mancante)"
        }
    }
}

struct CheckRow<Trailing: View>: View {
    enum State { case ok, warning, neutral }
    let state: State
    let title: String
    let detail: String
    var trailing: String?
    @ViewBuilder var accessory: () -> Trailing

    init(state: State, title: String, detail: String, trailing: String? = nil,
         @ViewBuilder accessory: @escaping () -> Trailing) {
        self.state = state
        self.title = title
        self.detail = detail
        self.trailing = trailing
        self.accessory = accessory
    }

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: state == .ok ? "checkmark.circle.fill" : state == .warning ? "exclamationmark.circle.fill" : "minus.circle.fill")
                .font(.title2)
                .foregroundStyle(state == .ok ? .green : state == .warning ? .orange : .secondary)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).fontWeight(.semibold)
                Text(detail).font(.callout).foregroundStyle(.secondary)
            }
            Spacer()
            if let trailing { Text(trailing).font(.callout.weight(.medium)).foregroundStyle(state == .ok ? .green : .orange) }
            accessory()
        }
    }
}

extension CheckRow where Trailing == EmptyView {
    init(state: State, title: String, detail: String, trailing: String? = nil) {
        self.init(state: state, title: title, detail: detail, trailing: trailing) { EmptyView() }
    }
}

struct ModeBanner: View {
    let dryRun: Bool

    var body: some View {
        Label {
            Text(dryRun
                 ? "**Modalità prova attiva:** in ogni step vedi cosa verrebbe fatto, ma nessun file viene toccato. Tutto finisce nel Registro."
                 : "**Modalità reale:** le voci che si ricreano vanno davvero nel Cestino o si puliscono con i comandi ufficiali. Residui e file tuoi restano solo da valutare.")
        } icon: { Image(systemName: dryRun ? "info.circle" : "exclamationmark.triangle") }
            .font(.callout)
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background((dryRun ? Color.blue : Color.orange).opacity(0.1), in: .rect(cornerRadius: 10))
    }
}

struct Footer<Content: View>: View {
    @ViewBuilder var content: () -> Content

    var body: some View {
        VStack(spacing: 0) {
            Divider()
            HStack(spacing: 10) { content() }
                .padding(.horizontal, 24).padding(.vertical, 12)
                .background(.bar)
        }
    }
}

// MARK: - Step di una categoria

private struct CategoryStep: View {
    @Environment(AppModel.self) private var model
    let session: GuidedSession
    let category: CategoryResult
    @State private var confirmItems: [CleanupItem]?

    private var backup: BackupStatus { model.backupStatus }
    private var selectable: [CleanupItem] {
        category.items.filter { session.availability($0, isProtected: false, backup: backup) == .selectable }
    }
    private var chosen: [CleanupItem] { session.selectedItems(category, backup: backup) }
    private var chosenBytes: Int64 { chosen.reduce(0) { $0 + $1.sizeBytes } }
    private var needsBackup: Bool {
        category.items.contains { session.availability($0, isProtected: false, backup: backup) == .needsBackup }
    }

    var body: some View {
        VStack(spacing: 0) {
            List {
                Section {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(alignment: .firstTextBaseline) {
                            Text(category.title).font(.title2.bold())
                            Spacer()
                            if !selectable.isEmpty {
                                Text("\(chosen.count) di \(selectable.count) selezionate").font(.callout).foregroundStyle(.secondary)
                            }
                            Button("Verifica di nuovo") {
                                Task {
                                    await model.scan(section: .category(category.id))
                                    if let fresh = model.report?.category(category.id) { session.verifyManual(fresh, log: model.log) }
                                }
                            }
                            .help("Rianalizza la categoria e riconosce le voci che hai tolto da te")
                        }
                        CategoryInfoLine(categoryID: category.id)
                        if needsBackup {
                            Label("Alcune voci non si ricreano: servono un backup di Time Machine più recente di \(model.settings.requiredBackupDays) giorni. Fino ad allora sono bloccate.",
                                  systemImage: "externaldrive.badge.exclamationmark")
                                .font(.callout).foregroundStyle(.orange)
                        }
                        ForEach(category.notes, id: \.self) { Label($0, systemImage: "info.circle").font(.callout).foregroundStyle(.secondary) }
                    }
                    .padding(.vertical, 6)
                }

                ForEach(category.groups) { group in
                    if !group.items.isEmpty || !group.protected.isEmpty {
                        Section(category.groups.count > 1 ? group.title : "") {
                            ForEach(group.items) { GuidedRow(session: session, item: $0, isProtected: false) }
                            ForEach(group.protected) { GuidedRow(session: session, item: $0, isProtected: true) }
                        }
                    }
                }

                if category.items.isEmpty { Text("Niente da fare in questa categoria.").foregroundStyle(.secondary) }
            }
            .onAppear { session.verifyManual(category, log: model.log) }

            Footer {
                if session.index == 0 {
                    Button("Annulla") { model.endGuided(rescan: false) }
                } else {
                    Button("Indietro") { session.back() }
                }
                Spacer()
                Button("Salta questo step") { session.skip(category.id); session.next() }.buttonStyle(.link)
                if selectable.isEmpty {
                    Button("Avanti") { session.next() }.buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
                } else {
                    Button("\(GuidedTexts.primaryVerb(category.id)) · \(ByteFormat.string(chosenBytes))\(session.dryRun ? " (prova)" : "")") {
                        // Ciò che non si ricrea si conferma voce per voce, vedendo l'elenco (§1.2).
                        if !session.dryRun && chosen.contains(where: { $0.safety != .regenerable }) {
                            confirmItems = chosen
                        } else {
                            perform(chosen)
                        }
                    }
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)
                    .disabled(chosen.isEmpty)
                }
            }
        }
        .alert("Spostare nel Cestino \(confirmItems?.count ?? 0) voci che non si ricreano?",
               isPresented: Binding(get: { confirmItems != nil }, set: { if !$0 { confirmItems = nil } })) {
            Button("Sposta nel Cestino") { if let items = confirmItems { perform(items) }; confirmItems = nil }
            Button("Annulla", role: .cancel) { confirmItems = nil }
        } message: {
            Text((confirmItems ?? []).map { "• \($0.title) (\(ByteFormat.string($0.sizeBytes)))" }.joined(separator: "\n")
                 + "\n\nSi recuperano dal Cestino. Per i servizi in /Library macOS ti chiederà la password.")
        }
    }

    private func perform(_ items: [CleanupItem]) {
        Task {
            await session.run(items, in: category, settings: model.settings, backup: model.backupStatus, log: model.log)
            model.logChanged()
            session.next()
        }
    }
}

private struct GuidedRow: View {
    @Environment(AppModel.self) private var model
    let session: GuidedSession
    let item: CleanupItem
    let isProtected: Bool
    @State private var confirmOne = false

    var body: some View {
        let availability = session.availability(item, isProtected: isProtected, backup: model.backupStatus)
        HStack(spacing: 12) {
            leading(availability).frame(width: 22)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(item.title).fontWeight(.medium).strikethrough(availability == .removedByUser)
                    Text(item.kind).font(.caption.monospaced()).padding(.horizontal, 5).padding(.vertical, 1)
                        .background(.secondary.opacity(0.12), in: .rect(cornerRadius: 4))
                    if item.confidence == .uncertain { Text("incerta").font(.caption2).foregroundStyle(.orange) }
                }
                Text(item.detail).font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                if let status = statusText(availability) {
                    Text(status).font(.caption).foregroundStyle(statusColor(availability))
                } else {
                    let parts = (isProtected ? [] : [actionLabel(item)])
                        + (item.categoryID == "leftovers" ? [activityText(item)].compactMap { $0 } : [])
                        + [item.note].compactMap { $0 }
                        + (item.requiresAdmin ? ["macOS ti chiederà la password"] : [])
                    if !parts.isEmpty { Text(parts.joined(separator: " · ")).font(.caption).foregroundStyle(.secondary) }
                }
            }
            Spacer()
            if let age = item.ageDays(now: Date()) {
                Text("\(age) gg").font(.callout.monospacedDigit())
                    .foregroundStyle(age >= model.settings.preselectDays ? .primary : Color.orange)
            }
            Text(ByteFormat.string(item.sizeBytes)).font(.body.monospacedDigit()).frame(minWidth: 70, alignment: .trailing)
            if item.categoryID == "leftovers" && [.selectable, .needsBackup].contains(availability) {
                Button("Tieni") { model.keep(item) }
                    .controlSize(.small)
                    .help("Non proporla più: la ritrovi in Impostazioni → Voci tenute")
            }
            if availability == .oneAtATime {
                Button("Sposta nel Cestino\(session.dryRun ? " (prova)" : "")") {
                    if session.dryRun { moveOne() } else { confirmOne = true }
                }
                .controlSize(.small)
                .alert("Spostare nel Cestino «\(item.title)»?", isPresented: $confirmOne) {
                    Button("Sposta nel Cestino") { moveOne() }
                    Button("Annulla", role: .cancel) {}
                } message: {
                    Text("È un file tuo (\(ByteFormat.string(item.sizeBytes))). Lo ritrovi nel Cestino finché non lo svuoti.")
                }
            }
            if let command = item.action.commandLine {
                Button {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(command, forType: .string)
                } label: { Image(systemName: "doc.on.doc") }
                .buttonStyle(.borderless).help("Copia comando: \(command)")
            }
            Button {
                if let url = item.url { NSWorkspace.shared.activateFileViewerSelecting([url]) }
            } label: { Image(systemName: "folder") }
            .buttonStyle(.borderless).help("Mostra nel Finder").disabled(item.url == nil || availability == .removedByUser)
        }
        .opacity(availability == .selectable || availability == .oneAtATime ? 1 : 0.6)
        .padding(.vertical, 2)
    }

    private func moveOne() {
        guard let category = model.report?.category(item.categoryID) else { return }
        Task {
            await session.run([item], in: category, settings: model.settings, backup: model.backupStatus, log: model.log)
            model.logChanged()
        }
    }

    @ViewBuilder private func leading(_ a: Availability) -> some View {
        switch a {
        case .selectable:
            Toggle("", isOn: Binding(
                get: { session.selected.contains(item.key) },
                set: { if $0 { session.selected.insert(item.key) } else { session.selected.remove(item.key) } }
            ))
            .toggleStyle(.checkbox).labelsHidden()
        case .done: Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
        case .removedByUser: Image(systemName: "person.crop.circle.badge.checkmark").foregroundStyle(.green)
        case .reportOnly: Image(systemName: "lock.fill").foregroundStyle(.secondary)
        case .needsBackup: Image(systemName: "externaldrive.badge.exclamationmark").foregroundStyle(.orange)
        case .needsClosedApp: Image(systemName: "app.badge").foregroundStyle(.orange)
        case .oneAtATime: Image(systemName: "person.crop.circle").foregroundStyle(.blue)
        }
    }

    private func statusText(_ a: Availability) -> String? {
        switch a {
        case .done: session.dryRun ? "Fatto (prova)" : "Fatto"
        case .removedByUser: "Tolta da te, verificata"
        case .needsBackup: "Bloccata: serve un backup recente"
        case .needsClosedApp(let name): "\(name) è aperta: verrà saltata"
        case .reportOnly where isProtected: "Protetta, non viene toccata"
        default: nil
        }
    }

    private func statusColor(_ a: Availability) -> Color {
        switch a {
        case .done, .removedByUser: .green
        case .needsBackup, .needsClosedApp: .orange
        default: .secondary
        }
    }
}

// MARK: - Riepilogo

private struct SummaryStep: View {
    @Environment(AppModel.self) private var model
    let session: GuidedSession
    let report: ScanReport
    @Binding var selection: SidebarItem?

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    HStack(spacing: 18) {
                        Image(systemName: "checkmark.circle.fill").font(.system(size: 48)).foregroundStyle(.green)
                        VStack(alignment: .leading, spacing: 4) {
                            Text(session.dryRun ? "Pulizia in prova completata" : "Pulizia completata")
                                .foregroundStyle(.secondary)
                            Text(session.dryRun
                                 ? "Si libererebbero circa \(ByteFormat.string(session.totalBytes))"
                                 : "\(ByteFormat.string(session.totalBytes)) liberati")
                                .font(.largeTitle.bold().monospacedDigit())
                        }
                    }

                    HStack(spacing: 14) {
                        SummaryCard(title: "Nel Cestino",
                                    value: "\(session.trashEntries.count) elementi · \(ByteFormat.string(session.trashEntries.reduce(0) { $0 + $1.bytes }))",
                                    caption: "Ripristinabili con «Rimetti al suo posto»")
                        SummaryCard(title: "Cache svuotate e comandi",
                                    value: ByteFormat.string(session.cacheEntries.reduce(0) { $0 + $1.bytes }),
                                    caption: "Si ricreano da sole quando servono")
                        if session.manualBytes > 0 {
                            SummaryCard(title: "Tolte da te", value: ByteFormat.string(session.manualBytes),
                                        caption: "Verificate da Lustro")
                        }
                    }

                    GroupBox {
                        Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 10) {
                            GridRow {
                                Text("#").foregroundStyle(.secondary)
                                Text("Step").foregroundStyle(.secondary)
                                Text("Cosa è stato fatto").foregroundStyle(.secondary)
                                Text("Liberati").foregroundStyle(.secondary).gridColumnAlignment(.trailing)
                            }
                            .font(.caption.weight(.semibold))
                            ForEach(Array(session.categorySteps.enumerated()), id: \.element) { i, id in
                                Divider()
                                GridRow {
                                    Text("\(i + 1)").foregroundStyle(.secondary)
                                    Text(report.category(id)?.title ?? id).fontWeight(.medium)
                                    Text(session.outcomeText(id)).foregroundStyle(.secondary)
                                    let bytes = session.outcomeBytes(id)
                                    Text(bytes > 0 ? ByteFormat.string(bytes) : "—").monospacedDigit()
                                }
                            }
                        }
                        .padding(8)
                    }

                    Label("Il Finder potrebbe non mostrare subito tutto lo spazio: macOS lo tiene negli snapshot di Time Machine e lo restituisce entro circa 24 ore. Svuota il Cestino quando sei sicuro che non ti serve nulla.",
                          systemImage: "clock.arrow.circlepath")
                        .font(.callout)
                        .padding(12)
                        .background(.blue.opacity(0.08), in: .rect(cornerRadius: 10))

                    ModeBanner(dryRun: session.dryRun)
                }
                .padding(32)
                .frame(maxWidth: 900, alignment: .leading)
                .frame(maxWidth: .infinity)
            }
            Footer {
                Button("Svuota il Cestino…") { model.showEmptyTrash = true }
                Button("Vedi il registro") { selection = .log }
                Spacer()
                Button("Fine") {
                    // Dopo azioni reali i numeri sono cambiati: si rifà l'analisi.
                    model.endGuided(rescan: session.changedDisk)
                }
                .buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
            }
        }
    }
}

private struct SummaryCard: View {
    let title: String
    let value: String
    let caption: String

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.caption).foregroundStyle(.secondary)
            Text(value).font(.title3.bold().monospacedDigit())
            Text(caption).font(.caption).foregroundStyle(.secondary)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.background.secondary, in: .rect(cornerRadius: 12))
    }
}
