import Foundation
import SwiftData

/// Все изменения задач идут через хранилище: оно применяет правила, сохраняет и пересчитывает пинки.
@MainActor
final class TaskStore: ObservableObject {
    let context: ModelContext
    var now: () -> Date = { .now }
    /// Вызывается после каждого изменения — сюда подписан планировщик уведомлений
    var onChange: (([TaskSnapshot]) -> Void)?
    /// Счётчик изменений, чтобы экраны без @Query могли обновиться
    @Published private(set) var revision = 0

    init(context: ModelContext) {
        self.context = context
    }

    // MARK: чтение

    func items() -> [TaskItem] {
        (try? context.fetch(FetchDescriptor<TaskItem>(sortBy: [SortDescriptor(\.createdAt)]))) ?? []
    }

    /// Все задачи в порядке создания (для импорта — в порядке файла)
    func snapshots() -> [TaskSnapshot] { items().map(\.snapshot).sorted(by: TaskOrder.byCreation) }

    func item(_ id: UUID) -> TaskItem? {
        var d = FetchDescriptor<TaskItem>(predicate: #Predicate { $0.id == id })
        d.fetchLimit = 1
        return try? context.fetch(d).first
    }

    func snapshot(_ id: UUID) -> TaskSnapshot? { item(id)?.snapshot }

    var inProgress: TaskSnapshot? { snapshots().first { $0.status == .doing } }

    // MARK: изменения

    @discardableResult
    func create(_ s: TaskSnapshot, isDemo: Bool = false) throws -> TaskSnapshot {
        var s = s
        s.title = s.title.trimmingCharacters(in: .whitespacesAndNewlines)
        try TaskRules.validate(s)
        try GoalRules.checkLink(goalID: s.goalID, stageID: s.stageID, goals: goals())
        if s.status == .doing, let other = TaskRules.inProgress(snapshots(), except: s.id) {
            throw RuleError.anotherInProgress(other.id)
        }
        context.insert(TaskItem(s, isDemo: isDemo))
        commit()
        return s
    }

    /// Сохранение из формы: название, описание и время/период. Статус doing/done формой не меняется.
    func update(_ s: TaskSnapshot) throws {
        guard let item = item(s.id) else { return }
        var s = s
        s.title = s.title.trimmingCharacters(in: .whitespacesAndNewlines)
        s.updatedAt = now()
        try TaskRules.validate(s)
        try GoalRules.checkLink(goalID: s.goalID, stageID: s.stageID, goals: goals())
        if s.status == .doing, let other = TaskRules.inProgress(snapshots(), except: s.id) {
            throw RuleError.anotherInProgress(other.id)
        }
        item.apply(s)
        commit()
    }

    func take(_ id: UUID) throws {
        try change(id) { try TaskRules.take($0, all: self.snapshots(), now: self.now()) }
    }

    func complete(_ id: UUID) throws {
        try change(id) { try TaskRules.complete($0, now: self.now()) }
    }

    /// Итог задачи — пишется после «Готово», можно поправить позже
    func setResult(_ id: UUID, _ text: String) throws {
        try change(id) {
            var t = $0
            t.result = text.trimmingCharacters(in: .whitespacesAndNewlines)
            t.updatedAt = self.now()
            return t
        }
    }

    /// Отметить или снять пункт чек-листа
    func toggleCheck(_ id: UUID, item checkID: UUID) throws {
        try change(id) {
            var t = $0
            if let i = t.checklist.firstIndex(where: { $0.id == checkID }) { t.checklist[i].done.toggle() }
            t.updatedAt = self.now()
            return t
        }
    }

    func returnToTodo(_ id: UUID, newStart: Date) throws {
        try change(id) { try TaskRules.returnToTodo($0, newStart: newStart, now: self.now()) }
    }

    func snooze(_ id: UUID, by delta: TimeInterval) throws {
        try change(id) { try TaskRules.snooze($0, by: delta, now: self.now()) }
    }

    func schedule(_ id: UUID, start: Date, due: Date) throws {
        try change(id) { try TaskRules.schedule($0, start: start, due: due, now: self.now()) }
    }

    func toBacklog(_ id: UUID, soft: SoftPeriod?) {
        try? change(id) { TaskRules.toBacklog($0, soft: soft, now: self.now()) }
    }

    func delete(_ id: UUID) {
        guard let item = item(id) else { return }
        context.delete(item)
        commit()
    }

    /// Применить импорт целиком (план уже проверен)
    func apply(_ plan: ImportPlan) {
        if plan.mode == .replace {
            for item in items() { context.delete(item) }
            for g in goalItems() { context.delete(g) }
        }
        for g in plan.goals {
            if plan.mode == .merge, let item = goalItem(g.id) {
                item.apply(g)
                item.isDemo = false
            } else {
                context.insert(GoalItem(g))
            }
        }
        for s in plan.upserts {
            if plan.mode == .merge, let item = item(s.id) {
                item.apply(s)
                item.isDemo = false
            } else {
                context.insert(TaskItem(s))
            }
        }
        commit()
    }

    func removeDemo() {
        for item in items() where item.isDemo { context.delete(item) }
        for g in goalItems() where g.isDemo { context.delete(g) }
        commit()
    }

    var hasDemo: Bool { items().contains { $0.isDemo } || goalItems().contains { $0.isDemo } }

    // MARK: цели

    func goalItems() -> [GoalItem] {
        (try? context.fetch(FetchDescriptor<GoalItem>(sortBy: [SortDescriptor(\.createdAt)]))) ?? []
    }

    func goals() -> [GoalSnapshot] { goalItems().map(\.snapshot) }

    func goalItem(_ id: UUID) -> GoalItem? {
        var d = FetchDescriptor<GoalItem>(predicate: #Predicate { $0.id == id })
        d.fetchLimit = 1
        return try? context.fetch(d).first
    }

    func goal(_ id: UUID) -> GoalSnapshot? { goalItem(id)?.snapshot }

    func tasks(ofGoal id: UUID) -> [TaskSnapshot] { snapshots().filter { $0.goalID == id } }

    @discardableResult
    func createGoal(_ g: GoalSnapshot, isDemo: Bool = false) throws -> GoalSnapshot {
        let n = GoalRules.normalized(g, now: now())
        try GoalRules.validate(n)
        context.insert(GoalItem(n, isDemo: isDemo))
        commit()
        return n
    }

    /// Правка цели: название, описание, этапы. Задачи удалённых этапов остаются в цели «без этапа».
    func updateGoal(_ g: GoalSnapshot) throws {
        guard let item = goalItem(g.id) else { return }
        let n = GoalRules.normalized(g, now: now())
        try GoalRules.validate(n)
        let kept = Set(n.stages.map(\.id))
        for t in items() where t.goalID == g.id {
            if let st = t.stageID, !kept.contains(st) { t.stageID = nil }
        }
        item.apply(n)
        commit()
    }

    func closeStage(_ goalID: UUID) throws {
        guard let item = goalItem(goalID) else { return }
        item.apply(try GoalRules.closeCurrent(item.snapshot, now: now()))
        commit()
    }

    func reopenStage(_ goalID: UUID) throws {
        guard let item = goalItem(goalID) else { return }
        item.apply(try GoalRules.reopenLast(item.snapshot))
        commit()
    }

    /// Удалить цель. По умолчанию задачи остаются и отвязываются; withTasks — удаляются вместе с ней
    /// (включая выполненные и архив). Пинки удалённых задач снимаются пересчётом в commit().
    func deleteGoal(_ id: UUID, withTasks: Bool = false) {
        guard let item = goalItem(id) else { return }
        for t in items() where t.goalID == id {
            if withTasks {
                context.delete(t)
            } else {
                t.goalID = nil
                t.stageID = nil
            }
        }
        context.delete(item)
        commit()
    }

    /// Сколько задач привязано к цели (все статусы, архив тоже)
    func taskCount(goal id: UUID) -> Int {
        items().filter { $0.goalID == id }.count
    }

    func refresh() { revision += 1 }

    // MARK: служебное

    private func change(_ id: UUID, _ f: (TaskSnapshot) throws -> TaskSnapshot) throws {
        guard let item = item(id) else { return }
        let n = try f(item.snapshot)
        item.apply(n)
        commit()
    }

    private func commit() {
        do { try context.save() } catch { print("save failed:", error) }
        revision += 1
        let all = snapshots()
        onChange?(all)
        WidgetBridge.publish(all)
    }
}
