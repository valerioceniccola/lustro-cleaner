import AppKit
import LustroCore
import ServiceManagement
import UserNotifications

/// Controllo automatico: ogni ora `NSBackgroundActivityScheduler` chiede se è il momento, e lo stesso al risveglio
/// del Mac, così se di notte dormiva l'analisi parte al mattino. L'appuntamento (default ogni giorno alle 4) è in
/// `ScheduleRule`. Non sveglia il Mac e funziona finché Lustro resta aperta in background, anche a finestra chiusa.
@MainActor
final class AutoChecker {
    private var scheduler: NSBackgroundActivityScheduler?
    private var wakeObserver: NSObjectProtocol?

    func start(_ model: AppModel) {
        guard scheduler == nil else { return }
        let s = NSBackgroundActivityScheduler(identifier: "it.valerioceniccola.lustro.check")
        s.repeats = true
        s.interval = 3600
        s.tolerance = 600
        s.qualityOfService = .utility
        s.schedule { [weak model] completion in
            Task(priority: .utility) { @MainActor in
                await model?.autoCheckIfDue()
                completion(.finished)
            }
        }
        scheduler = s
        wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification, object: nil, queue: .main
        ) { [weak model] _ in
            Task(priority: .utility) { @MainActor in
                // Un minuto di margine: appena sveglio il Mac ha altro da fare.
                try? await Task.sleep(for: .seconds(60))
                await model?.autoCheckIfDue()
            }
        }
    }
}

/// Le date che servono al controllo automatico, nelle preferenze dell'app.
enum AutoCheckDates {
    static var defaults: UserDefaults { .standard }

    static var firstSeen: Date {
        if let d = defaults.object(forKey: "lustro.firstSeen") as? Date { return d }
        let now = Date()
        defaults.set(now, forKey: "lustro.firstSeen")
        return now
    }

    static var lastRun: Date? {
        get { defaults.object(forKey: "lustro.lastAutoCheck") as? Date }
        set { defaults.set(newValue, forKey: "lustro.lastAutoCheck") }
    }

    static var lastAutoClean: Date? {
        get { defaults.object(forKey: "lustro.lastAutoClean") as? Date }
        set { defaults.set(newValue, forKey: "lustro.lastAutoClean") }
    }

    static var lastMonthlySummary: Date? {
        get { defaults.object(forKey: "lustro.lastMonthlySummary") as? Date }
        set { defaults.set(newValue, forKey: "lustro.lastMonthlySummary") }
    }
}

/// Notifiche con le azioni «Apri» e «Più tardi». «Apri» porta alla categoria (`lustro://category/<id>`).
final class Notifier: NSObject, UNUserNotificationCenterDelegate, @unchecked Sendable {
    static let shared = Notifier()
    static let categoryIdentifier = "lustro.category"

    /// Avviata con `swift run` non è un bundle: lì le notifiche non esistono.
    static var isAvailable: Bool { Bundle.main.bundleIdentifier != nil && Bundle.main.bundlePath.hasSuffix(".app") }

    func setUp() {
        guard Self.isAvailable else { return }
        let center = UNUserNotificationCenter.current()
        center.delegate = self
        let open = UNNotificationAction(identifier: "open", title: "Apri", options: [.foreground])
        let later = UNNotificationAction(identifier: "later", title: "Più tardi", options: [])
        center.setNotificationCategories([UNNotificationCategory(identifier: Self.categoryIdentifier,
                                                                 actions: [open, later], intentIdentifiers: [])])
    }

    func requestAuthorization() async -> Bool {
        guard Self.isAvailable else { return false }
        return (try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge])) ?? false
    }

    func post(_ notices: [Notice], delay: TimeInterval? = nil) async {
        guard Self.isAvailable, !notices.isEmpty, await requestAuthorization() else { return }
        for n in notices {
            let content = UNMutableNotificationContent()
            content.title = n.title
            content.body = n.body
            content.categoryIdentifier = Self.categoryIdentifier
            if let id = n.categoryID { content.userInfo = ["url": "lustro://category/\(id)"] }
            let trigger = delay.map { UNTimeIntervalNotificationTrigger(timeInterval: $0, repeats: false) }
            try? await UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: n.id, content: content, trigger: trigger))
        }
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
        let content = response.notification.request.content
        switch response.actionIdentifier {
        case "later":
            // «Più tardi»: la stessa notifica torna domani.
            let notice = Notice(id: response.notification.request.identifier, title: content.title, body: content.body,
                                categoryID: (content.userInfo["url"] as? String).flatMap { URL(string: $0)?.lastPathComponent })
            await post([notice], delay: 24 * 3600)
        case UNNotificationDismissActionIdentifier:
            break
        default:
            let url = (content.userInfo["url"] as? String).flatMap(URL.init(string:)) ?? URL(string: "lustro://overview")!
            await MainActor.run { AppModel.shared.open(url) }
        }
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        [.banner, .sound]
    }
}

/// Avvio al login con `SMAppService.mainApp`.
enum LoginItem {
    static var isEnabled: Bool { SMAppService.mainApp.status == .enabled }

    static func set(_ enabled: Bool) {
        do {
            if enabled { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
        } catch {
            NSLog("Lustro: avvio al login non modificato: \(error.localizedDescription)")
        }
    }
}
