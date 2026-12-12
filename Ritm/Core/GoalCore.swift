import Foundation

/// Этап цели. Закрывается вручную, по условию в тексте.
struct StageSnapshot: Codable, Equatable, Identifiable, Sendable {
    var id: UUID
    var title: String
    /// Условие закрытия — просто текст, по которому ты сам решаешь, что этап пройден
    var condition: String
    var closedAt: Date?

    init(id: UUID = UUID(), title: String, condition: String = "", closedAt: Date? = nil) {
        self.id = id
        self.title = title
        self.condition = condition
        self.closedAt = closedAt
    }

    var isClosed: Bool { closedAt != nil }
}

/// Палитра целей. Синий не входит — им рисуются задачи без цели, оранжевый — акцент приложения.
enum GoalColor: String, CaseIterable, Codable, Sendable {
    case violet, teal, pink, yellow, green, indigo

    var hex: UInt32 {
        switch self {
        case .violet: 0xA78BFA
        case .teal: 0x2DD4BF
        case .pink: 0xF472B6
        case .yellow: 0xFACC15
        case .green: 0x4ADE80
        case .indigo: 0x818CF8
        }
    }

    var title: String {
        switch self {
        case .violet: "Фиолетовый"
        case .teal: "Бирюзовый"
        case .pink: "Розовый"
        case .yellow: "Жёлтый"
        case .green: "Зелёный"
        case .indigo: "Индиго"
        }
    }

    /// Стабильный цвет по id: одинаковый при каждом запуске (hashValue в Swift меняется между запусками — не годится)
    static func auto(for id: UUID) -> GoalColor {
        let u = id.uuid
        let sum = [u.0, u.1, u.2, u.3, u.4, u.5, u.6, u.7, u.8, u.9, u.10, u.11, u.12, u.13, u.14, u.15]
            .reduce(0) { $0 &+ Int($1) }
        return allCases[sum % allCases.count]
    }
}

/// Цель: упорядоченный список этапов от старта к концу
struct GoalSnapshot: Equatable, Identifiable, Sendable {
    var id: UUID
    var title: String
    var notes: String
    var stages: [StageSnapshot]
    var createdAt: Date
    var completedAt: Date?
    /// Цвет, выбранный руками; nil — цвет по умолчанию, стабильный для цели
    var color: GoalColor?

    init(id: UUID = UUID(), title: String, notes: String = "", stages: [StageSnapshot],
         createdAt: Date = .now, completedAt: Date? = nil, color: GoalColor? = nil) {
        self.id = id
        self.title = title
        self.notes = notes
        self.stages = stages
        self.createdAt = createdAt
        self.completedAt = completedAt
        self.color = color
    }

    /// Цвет для интерфейса: выбранный или стабильный по id
    var displayColor: GoalColor { color ?? GoalColor.auto(for: id) }

    var closedCount: Int { stages.filter(\.isClosed).count }

    /// Доля закрытых этапов, 0…1
    var progress: Double { stages.isEmpty ? 0 : Double(closedCount) / Double(stages.count) }

    /// Текущий этап — первый незакрытый (этапы закрываются строго по порядку)
    var currentIndex: Int? { stages.firstIndex { !$0.isClosed } }
    var currentStage: StageSnapshot? { currentIndex.map { stages[$0] } }

    /// Последний закрытый — только его можно открыть обратно
    var lastClosedIndex: Int? { stages.lastIndex { $0.isClosed } }

    var isCompleted: Bool { completedAt != nil }

    /// Номер этапа с 1, для подписи «этап 3»
    func number(of stageID: UUID) -> Int? { stages.firstIndex { $0.id == stageID }.map { $0 + 1 } }
}

enum GoalError: Error, Equatable, LocalizedError {
    case emptyTitle
    case noStages
    case emptyStageTitle(Int)
    case nothingToClose
    case nothingToReopen
    case closedOutOfOrder
    case stageNotInGoal

    var errorDescription: String? {
        switch self {
        case .emptyTitle: return "Нужно название цели"
        case .noStages: return "Нужен хотя бы один этап"
        case .emptyStageTitle(let n): return "У этапа \(n) нет названия"
        case .nothingToClose: return "Все этапы уже закрыты"
        case .nothingToReopen: return "Нет закрытых этапов"
        case .closedOutOfOrder: return "Этапы закрываются по порядку: закрытые должны идти подряд с первого"
        case .stageNotInGoal: return "Этот этап не из выбранной цели"
        }
    }
}

enum GoalRules {
    static func validate(_ g: GoalSnapshot) throws {
        if g.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { throw GoalError.emptyTitle }
        if g.stages.isEmpty { throw GoalError.noStages }
        for (i, s) in g.stages.enumerated() where s.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            throw GoalError.emptyStageTitle(i + 1)
        }
        // закрытые этапы — сплошной префикс
        if let firstOpen = g.currentIndex, g.stages[firstOpen...].contains(where: \.isClosed) {
            throw GoalError.closedOutOfOrder
        }
    }

    /// Закрыть текущий этап. Если он был последним — цель выполнена.
    static func closeCurrent(_ g: GoalSnapshot, now: Date = .now) throws -> GoalSnapshot {
        guard let i = g.currentIndex else { throw GoalError.nothingToClose }
        var n = g
        n.stages[i].closedAt = now
        if n.currentIndex == nil { n.completedAt = now }
        return n
    }

    /// Открыть обратно последний закрытый этап (на случай мисклика). Выполненная цель возвращается в работу.
    static func reopenLast(_ g: GoalSnapshot) throws -> GoalSnapshot {
        guard let i = g.lastClosedIndex else { throw GoalError.nothingToReopen }
        var n = g
        n.stages[i].closedAt = nil
        n.completedAt = nil
        return n
    }

    /// Сохранение после правки: completedAt пересчитывается по этапам
    static func normalized(_ g: GoalSnapshot, now: Date = .now) -> GoalSnapshot {
        var n = g
        n.title = n.title.trimmingCharacters(in: .whitespacesAndNewlines)
        for i in n.stages.indices {
            n.stages[i].title = n.stages[i].title.trimmingCharacters(in: .whitespacesAndNewlines)
            n.stages[i].condition = n.stages[i].condition.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        let allClosed = !n.stages.isEmpty && n.currentIndex == nil
        if allClosed && n.completedAt == nil { n.completedAt = n.stages.compactMap(\.closedAt).max() ?? now }
        if !allClosed { n.completedAt = nil }
        return n
    }

    /// Привязка задачи: этап должен принадлежать цели; без цели нет и этапа
    static func checkLink(goalID: UUID?, stageID: UUID?, goals: [GoalSnapshot]) throws {
        guard let stageID else { return }
        guard let goalID, let goal = goals.first(where: { $0.id == goalID }),
              goal.stages.contains(where: { $0.id == stageID }) else { throw GoalError.stageNotInGoal }
    }

    /// «◎ Ритм 1.0 · этап 3»
    static func label(goalID: UUID?, stageID: UUID?, goals: [GoalSnapshot]) -> String? {
        guard let goalID, let goal = goals.first(where: { $0.id == goalID }) else { return nil }
        var s = "◎ " + goal.title
        if let stageID, let n = goal.number(of: stageID) { s += " · этап \(n)" }
        return s
    }
}
