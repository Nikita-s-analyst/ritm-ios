import Foundation
import ActivityKit
import UIKit

/// Плашка на экране блокировки и в Dynamic Island для задачи в работе.
/// Задача взята — плашка появляется; закрыта или вернулась — исчезает.
@MainActor
final class LiveActivityManager {
    static let shared = LiveActivityManager()
    /// Выключатель в «Ещё»: по умолчанию включено
    nonisolated static let enabledKey = "liveActivityEnabled"
    var enabled = true
    var userEnabled: Bool { UserDefaults.standard.object(forKey: Self.enabledKey) as? Bool ?? true }
    /// Последняя ошибка запуска — для диагностики в «Ещё»
    private(set) var lastError: String?

    var statusText: String {
        guard userEnabled else { return "выключено" }
        guard ActivityAuthorizationInfo().areActivitiesEnabled else { return "выключены в настройках iOS" }
        if let lastError { return "ошибка: \(lastError)" }
        return Activity<RitmActivityAttributes>.activities.isEmpty ? "включены, плашки нет" : "плашка показана"
    }

    func sync(_ tasks: [TaskSnapshot], goals: [GoalSnapshot]) {
        guard enabled else { return }
        let current = tasks.first { $0.status == .doing }
        let running = Activity<RitmActivityAttributes>.activities

        guard userEnabled, let current, let taken = current.takenAt ?? current.startAt, let due = current.dueAt else {
            for a in running { Task { await a.end(nil, dismissalPolicy: .immediate) } }
            return
        }
        let goal = current.goalID.flatMap { id in goals.first { $0.id == id } }
        let state = RitmActivityAttributes.ContentState(
            title: current.title, takenAt: taken, dueAt: due,
            goalLabel: GoalRules.label(goalID: current.goalID, stageID: current.stageID, goals: goals),
            goalColor: goal?.displayColor.hex,
            checked: current.checkedCount, total: current.checklist.count)
        let content = ActivityContent(state: state, staleDate: nil)

        for a in running where a.attributes.taskID != current.id.uuidString {
            Task { await a.end(nil, dismissalPolicy: .immediate) }
        }
        if let same = running.first(where: { $0.attributes.taskID == current.id.uuidString }) {
            Task { await same.update(content) }
            return
        }
        // Запустить плашку можно только когда приложение открыто; из фона — при следующем открытии
        guard UIApplication.shared.applicationState == .active,
              ActivityAuthorizationInfo().areActivitiesEnabled else { return }
        do {
            _ = try Activity.request(attributes: RitmActivityAttributes(taskID: current.id.uuidString),
                                     content: content, pushType: nil)
            lastError = nil
        } catch {
            lastError = error.localizedDescription
        }
    }
}

/// Действия, которые приходят с плашки
enum LiveActivityActions {
    @MainActor
    static func complete(_ taskID: String) async {
        guard let id = UUID(uuidString: taskID) else { return }
        let store = AppEnv.shared.store
        guard store.snapshot(id)?.status == .doing else { return }
        try? store.complete(id)
    }
}
