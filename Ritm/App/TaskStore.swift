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

    func snapshots() -> [TaskSnapshot] { items().map(\.snapshot) }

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
        commit()
    }

    var hasDemo: Bool { items().contains { $0.isDemo } }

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
