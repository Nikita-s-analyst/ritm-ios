import Foundation
import WidgetKit

/// Отдаёт виджету текущую задачу и просит его перерисоваться
enum WidgetBridge {
    static func publish(_ tasks: [TaskSnapshot]) {
        let snap = make(from: tasks)
        guard let data = try? JSONEncoder().encode(snap) else { return }
        WidgetShared.defaults?.set(data, forKey: WidgetShared.key)
        WidgetCenter.shared.reloadAllTimelines()
    }

    static func make(from tasks: [TaskSnapshot], now: Date = .now) -> WidgetSnapshot {
        let current = tasks.first { $0.status == .doing }
        let next = tasks.filter { $0.status == .todo }.min { ($0.startAt ?? .distantFuture) < ($1.startAt ?? .distantFuture) }
        return WidgetSnapshot(currentTitle: current?.title, currentDue: current?.dueAt,
                              nextTitle: next?.title, nextStart: next?.startAt, writtenAt: now)
    }
}
