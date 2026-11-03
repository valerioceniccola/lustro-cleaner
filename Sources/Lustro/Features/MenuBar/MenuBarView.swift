import AppKit
import LustroCore
import SwiftUI

/// L'icona nella barra dei menu: le scintille, con un puntino quando qualcosa è sopra soglia.
struct MenuBarIcon: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        // Le immagini si creano una volta sola: un'immagine nuova a ogni disegno fa ridisegnare la barra all'infinito.
        Image(nsImage: model.hasAboveThreshold ? Self.withDot : Self.plain)
            .onAppear { model.openMainWindow = { openWindow(id: "main") } }
    }

    @MainActor static let plain = image(dot: false)
    @MainActor static let withDot = image(dot: true)

    static func image(dot: Bool) -> NSImage {
        let size = NSSize(width: 20, height: 16)
        let image = NSImage(size: size, flipped: false) { rect in
            let config = NSImage.SymbolConfiguration(pointSize: 13, weight: .medium)
            if let symbol = NSImage(systemSymbolName: "sparkles", accessibilityDescription: "Lustro")?.withSymbolConfiguration(config) {
                let s = symbol.size
                symbol.draw(in: NSRect(x: (rect.width - s.width) / 2 - (dot ? 2 : 0), y: (rect.height - s.height) / 2,
                                       width: s.width, height: s.height))
            }
            if dot {
                NSColor.black.setFill()
                NSBezierPath(ovalIn: NSRect(x: rect.width - 6, y: rect.height - 6, width: 5, height: 5)).fill()
            }
            return true
        }
        image.isTemplate = true   // prende il colore della barra dei menu, chiara o scura
        return image
    }
}

/// La finestrella che si apre dall'icona.
struct MenuBarView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if model.settings.dryRun {
                Label("Modalità prova: Lustro non tocca nessun file", systemImage: "eye")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.blue)
                    .padding(.horizontal, 8).padding(.vertical, 4)
                    .background(.blue.opacity(0.12), in: .capsule)
            }
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Macintosh HD").font(.caption).foregroundStyle(.secondary)
                    if let disk = model.report?.disk {
                        Text("\(ByteFormat.string(disk.freeBytes)) liberi").font(.title.bold().monospacedDigit())
                        Text("su \(ByteFormat.string(disk.totalBytes))").font(.caption).foregroundStyle(.secondary)
                    }
                }
                Spacer()
                if model.isScanning {
                    ProgressView().controlSize(.small)
                }
            }

            if let report = model.report {
                VStack(spacing: 6) {
                    ForEach(report.categories) { c in
                        Button { show(.category(c.id)) } label: {
                            HStack {
                                Image(systemName: CategoryStyle.icon(c.id)).frame(width: 18).foregroundStyle(.secondary)
                                Text(c.title)
                                Spacer()
                                StatusBadge(category: c)
                                Text(ByteFormat.string(c.displayBytes)).monospacedDigit().foregroundStyle(.secondary)
                                    .frame(minWidth: 60, alignment: .trailing)
                            }
                            .contentShape(.rect)
                        }
                        .buttonStyle(.plain)
                    }
                }
                Text("Ultima analisi \(report.date.formatted(.relative(presentation: .named)))\(model.settings.autoCheck ? " · prossima \(model.nextAutoCheck.formatted(.relative(presentation: .named)))" : "")")
                    .font(.caption).foregroundStyle(.secondary)
            }

            Divider()
            Button {
                if model.guided == nil { model.startGuided() }
                show(.guided)
            } label: { Label("Avvia pulizia guidata", systemImage: "wand.and.sparkles").frame(maxWidth: .infinity) }
            .buttonStyle(.borderedProminent)
            .disabled(model.report == nil || model.isScanning)
            HStack {
                Button("Apri Lustro") { show(.overview) }
                Button("Analizza ora") { Task { await model.scan() } }.disabled(model.isScanning)
                Spacer()
                Button("Esci") { NSApp.terminate(nil) }
            }
        }
        .padding(16)
        .frame(width: 340)
        .onAppear { model.openMainWindow = { openWindow(id: "main") } }
    }

    private func show(_ section: SidebarItem) {
        model.pendingSelection = section
        NSApp.setActivationPolicy(.regular)
        openWindow(id: "main")
        NSApp.activate()
    }
}
