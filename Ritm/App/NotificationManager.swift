import Foundation
import UserNotifications
import UIKit

/// Пинки: раскладывает уведомления по плану NagPlanner и обрабатывает кнопки в них.
@MainActor
final class NotificationManager: NSObject, ObservableObject {
    static let shared = NotificationManager()

    enum Category {
        static let start = "NAG_START"
        static let startNeedsApp = "NAG_START_APP"
        static let due = "NAG_DUE"
        static let info = "INFO"
    }

    enum Action {
        static let take = "TAKE"
        static let takeInApp = "TAKE_APP"
        static let done = "DONE"
        static let notDone = "NOT_DONE"
        static let snooze15 = "SNOOZE15"
        static let snooze60 = "SNOOZE60"
    }

    static let nagPrefix = "nag-"
    static let resignID = "resign-reminder"
    static let conflictKey = "pendingConflictTaskID"

    weak var store: TaskStore?
    var planner = NagPlanner()
    /// В UI-тестах уведомления выключены: без системных диалогов и без реальных пинков
    var enabled = true

    /// Нажали «В работе», а в работе уже другая задача — экран «Сейчас» покажет вопрос
    @Published var pendingConflictTaskID: UUID?
    @Published private(set) var lastPlanned: [Nag] = []
    @Published private(set) var diagnostics = Diagnostics()

    struct Diagnostics: Equatable {
        var authorization = "—"
        var timeSensitive = "—"
        var pending = 0
        var nextFire: Date?
    }

    private var center: UNUserNotificationCenter { UNUserNotificationCenter.current() }

    func configure() {
        guard enabled else { return }
        center.delegate = self
        let take = UNNotificationAction(identifier: Action.take, title: "В работе", options: [])
        let takeInApp = UNNotificationAction(identifier: Action.takeInApp, title: "В работе", options: [.foreground])
        let done = UNNotificationAction(identifier: Action.done, title: "Готово", options: [])
        let notDone = UNNotificationAction(identifier: Action.notDone, title: "Не готово", options: [])
        let s15 = UNNotificationAction(identifier: Action.snooze15, title: "+15 минут", options: [])
        let s60 = UNNotificationAction(identifier: Action.snooze60, title: "+1 час", options: [])
        center.setNotificationCategories([
            UNNotificationCategory(identifier: Category.start, actions: [take, s15, s60], intentIdentifiers: []),
            UNNotificationCategory(identifier: Category.startNeedsApp, actions: [takeInApp, s15, s60], intentIdentifiers: []),
            UNNotificationCategory(identifier: Category.due, actions: [done, notDone], intentIdentifiers: []),
            UNNotificationCategory(identifier: Category.info, actions: [], intentIdentifiers: [])
        ])
        if let raw = UserDefaults.standard.string(forKey: Self.conflictKey), let id = UUID(uuidString: raw) {
            pendingConflictTaskID = id
        }
    }

    func requestAuthorization() async {
        guard enabled else { return }
        _ = try? await center.requestAuthorization(options: [.alert, .sound, .badge])
        await refreshDiagnostics()
    }

    /// Пересобрать очередь пинков с нуля
    func reschedule(_ tasks: [TaskSnapshot]) {
        let plan = planner.plan(tasks: tasks, now: .now)
        lastPlanned = plan
        guard enabled else { return }
        let center = self.center
        Task {
            let pending = await center.pendingNotificationRequests().map(\.identifier).filter { $0.hasPrefix(Self.nagPrefix) }
            center.removePendingNotificationRequests(withIdentifiers: pending)
            // доставленные пинки устарели — убираем, чтобы не копилась стопка
            let delivered = await center.deliveredNotifications().map(\.request.identifier).filter { $0.hasPrefix(Self.nagPrefix) }
            center.removeDeliveredNotifications(withIdentifiers: delivered)
            for (i, nag) in plan.enumerated() {
                try? await center.add(Self.request(nag, index: i))
            }
            await self.scheduleResignReminder()
            await self.refreshDiagnostics()
        }
    }

    static func request(_ nag: Nag, index: Int) -> UNNotificationRequest {
        let c = UNMutableNotificationContent()
        c.title = NagText.title(nag)
        c.body = NagText.body(nag)
        c.sound = .default
        c.threadIdentifier = "nags"
        c.interruptionLevel = .timeSensitive
        c.userInfo = ["taskID": nag.taskID.uuidString]
        switch nag.kind {
        case .start: c.categoryIdentifier = nag.takeNeedsApp ? Category.startNeedsApp : Category.start
        case .due: c.categoryIdentifier = Category.due
        }
        let comps = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute, .second], from: nag.fireDate)
        let trigger = UNCalendarNotificationTrigger(dateMatching: comps, repeats: false)
        return UNNotificationRequest(identifier: nagPrefix + String(index), content: c, trigger: trigger)
    }

    private func scheduleResignReminder() async {
        center.removePendingNotificationRequests(withIdentifiers: [Self.resignID])
        guard let expiry = Signing.expirationDate(), let at = Signing.reminderDate(for: expiry) else { return }
        let c = UNMutableNotificationContent()
        c.title = "Завтра «Ритм» перестанет открываться"
        c.body = "Переподпиши его через Sideloadly тем же Apple ID. Не удаляй приложение — пропадут задачи."
        c.sound = .default
        c.categoryIdentifier = Category.info
        let comps = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: at)
        try? await center.add(UNNotificationRequest(identifier: Self.resignID, content: c,
                                                    trigger: UNCalendarNotificationTrigger(dateMatching: comps, repeats: false)))
    }

    func refreshDiagnostics() async {
        guard enabled else { return }
        let s = await center.notificationSettings()
        var d = Diagnostics()
        switch s.authorizationStatus {
        case .authorized: d.authorization = "разрешены"
        case .denied: d.authorization = "запрещены"
        case .notDetermined: d.authorization = "не спрашивали"
        case .provisional: d.authorization = "тихие"
        case .ephemeral: d.authorization = "временные"
        @unknown default: d.authorization = "?"
        }
        d.timeSensitive = Self.describe(s.timeSensitiveSetting)
        let pending = await center.pendingNotificationRequests()
        d.pending = pending.count
        d.nextFire = pending.compactMap { ($0.trigger as? UNCalendarNotificationTrigger)?.nextTriggerDate() }.min()
        diagnostics = d
    }

    private static func describe(_ s: UNNotificationSetting) -> String {
        switch s {
        case .enabled: return "работает"
        case .disabled: return "выключено"
        case .notSupported: return "не поддерживается (нет права в подписи)"
        @unknown default: return "?"
        }
    }

    // MARK: кнопки в уведомлениях

    func handle(action: String, taskID: UUID) {
        guard let store else { return }
        do {
            switch action {
            case Action.take:
                do {
                    try store.take(taskID)
                } catch RuleError.anotherInProgress(_) {
                    // пока пинок висел, в работу взяли другую задачу — решать в приложении
                    askInApp(taskID)
                }
            case Action.takeInApp:
                if store.inProgress == nil || store.inProgress?.id == taskID {
                    try store.take(taskID)
                } else {
                    askInApp(taskID)
                }
            case Action.done: try store.complete(taskID)
            case Action.notDone:
                // задача идёт дальше, пинков больше нет; плашка переходит в «сверх плана»
                LiveActivityManager.shared.sync(store.snapshots(), goals: store.goals())
            case Action.snooze15: try store.snooze(taskID, by: 15 * 60)
            case Action.snooze60: try store.snooze(taskID, by: 3600)
            default: break   // просто открыли уведомление
            }
        } catch {
            print("notification action failed:", error)
            reschedule(store.snapshots())
        }
    }

    private func askInApp(_ taskID: UUID) {
        pendingConflictTaskID = taskID
        UserDefaults.standard.set(taskID.uuidString, forKey: Self.conflictKey)
    }

    func clearConflict() {
        pendingConflictTaskID = nil
        UserDefaults.standard.removeObject(forKey: Self.conflictKey)
    }
}

extension NotificationManager: UNUserNotificationCenterDelegate {
    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter,
                                            didReceive response: UNNotificationResponse,
                                            withCompletionHandler completionHandler: @escaping () -> Void) {
        let action = response.actionIdentifier
        let raw = response.notification.request.content.userInfo["taskID"] as? String
        let done = UncheckedBox(completionHandler)
        Task { @MainActor in
            if let raw, let id = UUID(uuidString: raw) {
                NotificationManager.shared.handle(action: action, taskID: id)
            }
            done.value()
        }
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter,
                                            willPresent notification: UNNotification,
                                            withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner, .sound, .list])
    }
}

/// Обёртка, чтобы передать completionHandler в главный поток без предупреждений о Sendable
struct UncheckedBox<T>: @unchecked Sendable {
    let value: T
    init(_ value: T) { self.value = value }
}

/// Нужен, чтобы делегат уведомлений назначался до конца запуска — иначе кнопки из фона теряются
final class AppDelegate: NSObject, UIApplicationDelegate {
    func application(_ application: UIApplication,
                     didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        MainActor.assumeIsolated {
            _ = AppEnv.shared
            NotificationManager.shared.configure()
        }
        return true
    }
}
