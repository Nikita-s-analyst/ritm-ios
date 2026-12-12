import Foundation
import ActivityKit
import AppIntents

// Общее для приложения и расширения: данные плашки Live Activity и кнопка «Готово» на ней.
// Файл собирается в обе цели; в расширении задан флаг WIDGET_EXTENSION.

struct RitmActivityAttributes: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        var title: String
        var takenAt: Date
        var dueAt: Date
        /// «◎ Ритм 1.0 · этап 3»
        var goalLabel: String?
        /// Цвет цели, 0xRRGGBB
        var goalColor: UInt32?
        var checked: Int
        var total: Int
    }

    /// id задачи — по нему кнопка «Готово» понимает, что закрывать
    var taskID: String
}

/// Кнопка «Готово» на плашке. LiveActivityIntent выполняется в процессе приложения (iOS будит его в фоне).
struct CompleteTaskIntent: LiveActivityIntent {
    static var title: LocalizedStringResource = "Готово"
    static var description = IntentDescription("Закрыть задачу, которая сейчас в работе")

    @Parameter(title: "Задача")
    var taskID: String

    init() { taskID = "" }
    init(taskID: String) { self.taskID = taskID }

    func perform() async throws -> some IntentResult {
        #if !WIDGET_EXTENSION
        await LiveActivityActions.complete(taskID)
        #endif
        return .result()
    }
}
