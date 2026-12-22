import AppKit
import Observation
import Sparkle

/// Aggiornamenti con Sparkle dalle Release di GitHub (`SUFeedURL` in Info.plist).
/// All'avvio e ogni 4 ore controlla se c'è una versione nuova e propone di installarla. Se Lustro è in background
/// manda una notifica al posto della finestra. Procedura di rilascio: docs/RELEASING.md
@MainActor @Observable
final class Updates: NSObject {
    static let shared = Updates()

    /// La versione nuova trovata e non ancora installata: la mostrano la barra della finestra e le Impostazioni.
    private(set) var availableVersion: String?
    private(set) var canCheck = false

    @ObservationIgnored private var controller: SPUStandardUpdaterController?
    @ObservationIgnored private var observation: NSKeyValueObservation?

    /// Avviata con `swift run`, o compilata senza la chiave degli aggiornamenti, Lustro non si aggiorna da sola.
    static var isAvailable: Bool {
        Notifier.isAvailable && !(Bundle.main.object(forInfoDictionaryKey: "SUPublicEDKey") as? String ?? "").isEmpty
    }

    static var currentVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "di sviluppo"
    }

    func start() {
        guard Self.isAvailable, controller == nil else { return }
        let c = SPUStandardUpdaterController(startingUpdater: true, updaterDelegate: self, userDriverDelegate: self)
        controller = c
        canCheck = c.updater.canCheckForUpdates
        observation = c.updater.observe(\.canCheckForUpdates, options: [.new]) { [weak self] _, change in
            let value = change.newValue ?? false
            Task { @MainActor [weak self] in self?.canCheck = value }
        }
    }

    var automaticallyChecks: Bool {
        get { access(keyPath: \.automaticallyChecks); return controller?.updater.automaticallyChecksForUpdates ?? false }
        set { withMutation(keyPath: \.automaticallyChecks) { controller?.updater.automaticallyChecksForUpdates = newValue } }
    }

    /// Controllo chiesto dall'utente, o ritorno su un aggiornamento già trovato: mostra la finestra di Sparkle.
    func check() { controller?.checkForUpdates(nil) }
}

extension Updates: SPUUpdaterDelegate {
    /// Mai riavviare a metà di una pulizia: l'installazione aspetta che finisca.
    func updater(_ updater: SPUUpdater, shouldPostponeRelaunchForUpdate item: SUAppcastItem,
                 untilInvokingBlock installHandler: @escaping () -> Void) -> Bool {
        guard AppModel.shared.isCleaning else { return false }
        Task {
            while AppModel.shared.isCleaning { try? await Task.sleep(for: .seconds(1)) }
            installHandler()
        }
        return true
    }

    func updater(_ updater: SPUUpdater, didFindValidUpdate item: SUAppcastItem) {
        availableVersion = item.displayVersionString
    }

    func updaterDidNotFindUpdate(_ updater: SPUUpdater) { availableVersion = nil }

    func updater(_ updater: SPUUpdater, userDidMake choice: SPUUserUpdateChoice,
                 forUpdate updateItem: SUAppcastItem, state: SPUUserUpdateState) {
        if choice == .skip { availableVersion = nil }
    }
}

/// Sparkle chiama questi metodi sul thread principale.
extension Updates: SPUStandardUserDriverDelegate {
    nonisolated var supportsGentleScheduledUpdateReminders: Bool { true }

    /// In background (senza finestra né Dock) la finestra di Sparkle comparirebbe dietro alle altre: meglio una notifica.
    nonisolated func standardUserDriverShouldHandleShowingScheduledUpdate(_ update: SUAppcastItem,
                                                                         andInImmediateFocus immediateFocus: Bool) -> Bool {
        MainActor.assumeIsolated { NSApp.activationPolicy() == .regular }
    }

    nonisolated func standardUserDriverWillHandleShowingUpdate(_ handleShowingUpdate: Bool, forUpdate update: SUAppcastItem,
                                                              state: SPUUserUpdateState) {
        guard !handleShowingUpdate else { return }
        let version = update.displayVersionString
        Task { @MainActor in await Notifier.shared.postUpdate(version: version) }
    }
}
