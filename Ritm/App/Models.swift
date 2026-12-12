import Foundation
import SwiftData

// Модели базы. Каждая версия схемы — своя копия моделей внутри SchemaVn.
// Правило: изменил модель — заведи SchemaV(n+1), добавь шаг в RitmMigrationPlan
// и проверь тестом MigrationTests, что база прошлой версии открывается без потерь.

typealias TaskItem = SchemaV4.TaskItem
typealias GoalItem = SchemaV4.GoalItem
typealias FinCategoryItem = SchemaV4.FinCategoryItem
typealias TransactionItem = SchemaV4.TransactionItem
typealias SavingsGoalItem = SchemaV4.SavingsGoalItem
typealias SavingsMoveItem = SchemaV4.SavingsMoveItem

// MARK: - V1 (до целей). Не трогать: нужна, чтобы открыть старую базу.

enum SchemaV1: VersionedSchema {
    static var versionIdentifier = Schema.Version(1, 0, 0)
    static var models: [any PersistentModel.Type] { [TaskItem.self] }

    @Model
    final class TaskItem {
        @Attribute(.unique) var id: UUID
        var title: String
        var notes: String
        var statusRaw: String
        var startAt: Date?
        var dueAt: Date?
        var softKindRaw: String?
        var softStart: Date?
        var takenAt: Date?
        var completedAt: Date?
        var createdAt: Date
        var updatedAt: Date
        var isDemo: Bool

        init(id: UUID, title: String, statusRaw: String, createdAt: Date) {
            self.id = id
            self.title = title
            self.notes = ""
            self.statusRaw = statusRaw
            self.createdAt = createdAt
            self.updatedAt = createdAt
            self.isDemo = false
        }
    }
}

// MARK: - V2: цели и этапы, у задачи — привязка к цели и этапу

enum SchemaV2: VersionedSchema {
    static var versionIdentifier = Schema.Version(2, 0, 0)
    static var models: [any PersistentModel.Type] { [TaskItem.self, GoalItem.self] }

    @Model
    final class TaskItem {
        @Attribute(.unique) var id: UUID
        var title: String
        var notes: String
        var statusRaw: String
        var startAt: Date?
        var dueAt: Date?
        var softKindRaw: String?
        var softStart: Date?
        var takenAt: Date?
        var completedAt: Date?
        var createdAt: Date
        var updatedAt: Date
        var isDemo: Bool
        var goalID: UUID?
        var stageID: UUID?

        init(_ s: TaskSnapshot, isDemo: Bool = false) {
            id = s.id
            title = s.title
            notes = s.notes
            statusRaw = s.status.rawValue
            startAt = s.startAt
            dueAt = s.dueAt
            softKindRaw = s.soft?.kind.rawValue
            softStart = s.soft?.start
            takenAt = s.takenAt
            completedAt = s.completedAt
            createdAt = s.createdAt
            updatedAt = s.updatedAt
            self.isDemo = isDemo
            goalID = s.goalID
            stageID = s.stageID
        }

        var status: TaskStatus { TaskStatus(rawValue: statusRaw) ?? .backlog }

        var snapshot: TaskSnapshot {
            var soft: SoftPeriod?
            if let k = softKindRaw.flatMap(SoftKind.init(rawValue:)), let s = softStart { soft = SoftPeriod(kind: k, start: s) }
            return TaskSnapshot(id: id, title: title, notes: notes, status: status, startAt: startAt, dueAt: dueAt,
                                soft: soft, takenAt: takenAt, completedAt: completedAt,
                                createdAt: createdAt, updatedAt: updatedAt, goalID: goalID, stageID: stageID)
        }

        func apply(_ s: TaskSnapshot) {
            title = s.title
            notes = s.notes
            statusRaw = s.status.rawValue
            startAt = s.startAt
            dueAt = s.dueAt
            softKindRaw = s.soft?.kind.rawValue
            softStart = s.soft?.start
            takenAt = s.takenAt
            completedAt = s.completedAt
            createdAt = s.createdAt
            updatedAt = s.updatedAt
            goalID = s.goalID
            stageID = s.stageID
        }
    }

    @Model
    final class GoalItem {
        @Attribute(.unique) var id: UUID
        var title: String
        var notes: String
        /// Этапы по порядку, JSON массива StageSnapshot
        var stagesData: Data
        var createdAt: Date
        var completedAt: Date?
        var isDemo: Bool

        init(_ g: GoalSnapshot, isDemo: Bool = false) {
            id = g.id
            title = g.title
            notes = g.notes
            stagesData = (try? JSONEncoder().encode(g.stages)) ?? Data()
            createdAt = g.createdAt
            completedAt = g.completedAt
            self.isDemo = isDemo
        }

        var snapshot: GoalSnapshot {
            let stages = (try? JSONDecoder().decode([StageSnapshot].self, from: stagesData)) ?? []
            return GoalSnapshot(id: id, title: title, notes: notes, stages: stages, createdAt: createdAt, completedAt: completedAt)
        }

        func apply(_ g: GoalSnapshot) {
            title = g.title
            notes = g.notes
            stagesData = (try? JSONEncoder().encode(g.stages)) ?? Data()
            createdAt = g.createdAt
            completedAt = g.completedAt
        }
    }
}

// MARK: - V3: итог и чек-лист у задачи, цвет у цели

enum SchemaV3: VersionedSchema {
    static var versionIdentifier = Schema.Version(3, 0, 0)
    static var models: [any PersistentModel.Type] { [TaskItem.self, GoalItem.self] }

    @Model
    final class TaskItem {
        @Attribute(.unique) var id: UUID
        var title: String
        var notes: String
        var statusRaw: String
        var startAt: Date?
        var dueAt: Date?
        var softKindRaw: String?
        var softStart: Date?
        var takenAt: Date?
        var completedAt: Date?
        var createdAt: Date
        var updatedAt: Date
        var isDemo: Bool
        var goalID: UUID?
        var stageID: UUID?
        /// Итог задачи; у старых записей — пустая строка
        var result: String = ""
        /// Чек-лист, JSON массива CheckItem; nil — пунктов нет
        var checklistData: Data?

        init(_ s: TaskSnapshot, isDemo: Bool = false) {
            id = s.id
            title = s.title
            notes = s.notes
            statusRaw = s.status.rawValue
            startAt = s.startAt
            dueAt = s.dueAt
            softKindRaw = s.soft?.kind.rawValue
            softStart = s.soft?.start
            takenAt = s.takenAt
            completedAt = s.completedAt
            createdAt = s.createdAt
            updatedAt = s.updatedAt
            self.isDemo = isDemo
            goalID = s.goalID
            stageID = s.stageID
            result = s.result
            checklistData = Self.encode(s.checklist)
        }

        var status: TaskStatus { TaskStatus(rawValue: statusRaw) ?? .backlog }

        var snapshot: TaskSnapshot {
            var soft: SoftPeriod?
            if let k = softKindRaw.flatMap(SoftKind.init(rawValue:)), let s = softStart { soft = SoftPeriod(kind: k, start: s) }
            let checklist = checklistData.flatMap { try? JSONDecoder().decode([CheckItem].self, from: $0) } ?? []
            return TaskSnapshot(id: id, title: title, notes: notes, status: status, startAt: startAt, dueAt: dueAt,
                                soft: soft, takenAt: takenAt, completedAt: completedAt,
                                createdAt: createdAt, updatedAt: updatedAt, goalID: goalID, stageID: stageID,
                                result: result, checklist: checklist)
        }

        func apply(_ s: TaskSnapshot) {
            title = s.title
            notes = s.notes
            statusRaw = s.status.rawValue
            startAt = s.startAt
            dueAt = s.dueAt
            softKindRaw = s.soft?.kind.rawValue
            softStart = s.soft?.start
            takenAt = s.takenAt
            completedAt = s.completedAt
            createdAt = s.createdAt
            updatedAt = s.updatedAt
            goalID = s.goalID
            stageID = s.stageID
            result = s.result
            checklistData = Self.encode(s.checklist)
        }

        private static func encode(_ c: [CheckItem]) -> Data? {
            c.isEmpty ? nil : try? JSONEncoder().encode(c)
        }
    }

    @Model
    final class GoalItem {
        @Attribute(.unique) var id: UUID
        var title: String
        var notes: String
        /// Этапы по порядку, JSON массива StageSnapshot
        var stagesData: Data
        var createdAt: Date
        var completedAt: Date?
        var isDemo: Bool
        /// Цвет из GoalColor; nil — автоматический
        var colorRaw: String?

        init(_ g: GoalSnapshot, isDemo: Bool = false) {
            id = g.id
            title = g.title
            notes = g.notes
            stagesData = (try? JSONEncoder().encode(g.stages)) ?? Data()
            createdAt = g.createdAt
            completedAt = g.completedAt
            self.isDemo = isDemo
            colorRaw = g.color?.rawValue
        }

        var snapshot: GoalSnapshot {
            let stages = (try? JSONDecoder().decode([StageSnapshot].self, from: stagesData)) ?? []
            return GoalSnapshot(id: id, title: title, notes: notes, stages: stages, createdAt: createdAt,
                                completedAt: completedAt, color: colorRaw.flatMap(GoalColor.init(rawValue:)))
        }

        func apply(_ g: GoalSnapshot) {
            title = g.title
            notes = g.notes
            stagesData = (try? JSONEncoder().encode(g.stages)) ?? Data()
            createdAt = g.createdAt
            completedAt = g.completedAt
            colorRaw = g.color?.rawValue
        }
    }
}

// MARK: - V4: финансы — категории, операции, цели накоплений и движения по ним. Задачи и цели как в V3

enum SchemaV4: VersionedSchema {
    static var versionIdentifier = Schema.Version(4, 0, 0)
    static var models: [any PersistentModel.Type] {
        [TaskItem.self, GoalItem.self, FinCategoryItem.self, TransactionItem.self, SavingsGoalItem.self, SavingsMoveItem.self]
    }

    @Model
    final class TaskItem {
        @Attribute(.unique) var id: UUID
        var title: String
        var notes: String
        var statusRaw: String
        var startAt: Date?
        var dueAt: Date?
        var softKindRaw: String?
        var softStart: Date?
        var takenAt: Date?
        var completedAt: Date?
        var createdAt: Date
        var updatedAt: Date
        var isDemo: Bool
        var goalID: UUID?
        var stageID: UUID?
        /// Итог задачи; у старых записей — пустая строка
        var result: String = ""
        /// Чек-лист, JSON массива CheckItem; nil — пунктов нет
        var checklistData: Data?

        init(_ s: TaskSnapshot, isDemo: Bool = false) {
            id = s.id
            title = s.title
            notes = s.notes
            statusRaw = s.status.rawValue
            startAt = s.startAt
            dueAt = s.dueAt
            softKindRaw = s.soft?.kind.rawValue
            softStart = s.soft?.start
            takenAt = s.takenAt
            completedAt = s.completedAt
            createdAt = s.createdAt
            updatedAt = s.updatedAt
            self.isDemo = isDemo
            goalID = s.goalID
            stageID = s.stageID
            result = s.result
            checklistData = Self.encode(s.checklist)
        }

        var status: TaskStatus { TaskStatus(rawValue: statusRaw) ?? .backlog }

        var snapshot: TaskSnapshot {
            var soft: SoftPeriod?
            if let k = softKindRaw.flatMap(SoftKind.init(rawValue:)), let s = softStart { soft = SoftPeriod(kind: k, start: s) }
            let checklist = checklistData.flatMap { try? JSONDecoder().decode([CheckItem].self, from: $0) } ?? []
            return TaskSnapshot(id: id, title: title, notes: notes, status: status, startAt: startAt, dueAt: dueAt,
                                soft: soft, takenAt: takenAt, completedAt: completedAt,
                                createdAt: createdAt, updatedAt: updatedAt, goalID: goalID, stageID: stageID,
                                result: result, checklist: checklist)
        }

        func apply(_ s: TaskSnapshot) {
            title = s.title
            notes = s.notes
            statusRaw = s.status.rawValue
            startAt = s.startAt
            dueAt = s.dueAt
            softKindRaw = s.soft?.kind.rawValue
            softStart = s.soft?.start
            takenAt = s.takenAt
            completedAt = s.completedAt
            createdAt = s.createdAt
            updatedAt = s.updatedAt
            goalID = s.goalID
            stageID = s.stageID
            result = s.result
            checklistData = Self.encode(s.checklist)
        }

        private static func encode(_ c: [CheckItem]) -> Data? {
            c.isEmpty ? nil : try? JSONEncoder().encode(c)
        }
    }

    @Model
    final class GoalItem {
        @Attribute(.unique) var id: UUID
        var title: String
        var notes: String
        /// Этапы по порядку, JSON массива StageSnapshot
        var stagesData: Data
        var createdAt: Date
        var completedAt: Date?
        var isDemo: Bool
        /// Цвет из GoalColor; nil — автоматический
        var colorRaw: String?

        init(_ g: GoalSnapshot, isDemo: Bool = false) {
            id = g.id
            title = g.title
            notes = g.notes
            stagesData = (try? JSONEncoder().encode(g.stages)) ?? Data()
            createdAt = g.createdAt
            completedAt = g.completedAt
            self.isDemo = isDemo
            colorRaw = g.color?.rawValue
        }

        var snapshot: GoalSnapshot {
            let stages = (try? JSONDecoder().decode([StageSnapshot].self, from: stagesData)) ?? []
            return GoalSnapshot(id: id, title: title, notes: notes, stages: stages, createdAt: createdAt,
                                completedAt: completedAt, color: colorRaw.flatMap(GoalColor.init(rawValue:)))
        }

        func apply(_ g: GoalSnapshot) {
            title = g.title
            notes = g.notes
            stagesData = (try? JSONEncoder().encode(g.stages)) ?? Data()
            createdAt = g.createdAt
            completedAt = g.completedAt
            colorRaw = g.color?.rawValue
        }
    }

    @Model
    final class FinCategoryItem {
        @Attribute(.unique) var id: UUID
        var name: String
        var color: Int64
        var isCustom: Bool
        var order: Int

        init(_ c: FinCategory) {
            id = c.id; name = c.name; color = Int64(c.color); isCustom = c.isCustom; order = c.order
        }
        var snapshot: FinCategory { FinCategory(id: id, name: name, color: UInt32(truncatingIfNeeded: color), isCustom: isCustom, order: order) }
        func apply(_ c: FinCategory) { name = c.name; color = Int64(c.color); isCustom = c.isCustom; order = c.order }
    }

    @Model
    final class TransactionItem {
        @Attribute(.unique) var id: UUID
        var kindRaw: String
        var amount: Int64
        var categoryID: UUID?
        var date: Date
        var note: String
        var createdAt: Date
        var isDemo: Bool

        init(_ t: Transaction, isDemo: Bool = false) {
            id = t.id; kindRaw = t.kind.rawValue; amount = t.amount; categoryID = t.categoryID
            date = t.date; note = t.note; createdAt = t.createdAt; self.isDemo = isDemo
        }
        var snapshot: Transaction {
            Transaction(id: id, kind: TxKind(rawValue: kindRaw) ?? .expense, amount: amount, categoryID: categoryID,
                        date: date, note: note, createdAt: createdAt)
        }
        func apply(_ t: Transaction) {
            kindRaw = t.kind.rawValue; amount = t.amount; categoryID = t.categoryID; date = t.date; note = t.note
        }
    }

    @Model
    final class SavingsGoalItem {
        @Attribute(.unique) var id: UUID
        var title: String
        var target: Int64
        var deadline: Date?
        var color: Int64
        var createdAt: Date
        var isDemo: Bool

        init(_ g: SavingsGoal, isDemo: Bool = false) {
            id = g.id; title = g.title; target = g.target; deadline = g.deadline; color = Int64(g.color)
            createdAt = g.createdAt; self.isDemo = isDemo
        }
        var snapshot: SavingsGoal {
            SavingsGoal(id: id, title: title, target: target, deadline: deadline, color: UInt32(truncatingIfNeeded: color), createdAt: createdAt)
        }
        func apply(_ g: SavingsGoal) { title = g.title; target = g.target; deadline = g.deadline; color = Int64(g.color) }
    }

    @Model
    final class SavingsMoveItem {
        @Attribute(.unique) var id: UUID
        var goalID: UUID
        var amount: Int64
        var date: Date
        var isDemo: Bool

        init(_ m: SavingsMove, isDemo: Bool = false) {
            id = m.id; goalID = m.goalID; amount = m.amount; date = m.date; self.isDemo = isDemo
        }
        var snapshot: SavingsMove { SavingsMove(id: id, goalID: goalID, amount: amount, date: date) }
    }
}

enum RitmMigrationPlan: SchemaMigrationPlan {
    static var schemas: [any VersionedSchema.Type] { [SchemaV1.self, SchemaV2.self, SchemaV3.self, SchemaV4.self] }
    static var stages: [MigrationStage] {
        // V1 → V2: новые необязательные поля у задачи и новая таблица целей — данные переносятся как есть
        // V2 → V3: итог (со значением по умолчанию), чек-лист и цвет (необязательные) — тоже без переноса руками
        [.lightweight(fromVersion: SchemaV1.self, toVersion: SchemaV2.self),
         .lightweight(fromVersion: SchemaV2.self, toVersion: SchemaV3.self),
         // V3 → V4: только новые таблицы финансов, задачи и цели не меняются
         .lightweight(fromVersion: SchemaV3.self, toVersion: SchemaV4.self)]
    }
}

enum Persistence {
    /// url — для тестов миграции; nil — стандартное место базы
    @MainActor
    static func makeContainer(inMemory: Bool, url: URL? = nil) throws -> ModelContainer {
        let schema = Schema(versionedSchema: SchemaV4.self)
        let config: ModelConfiguration
        if let url {
            config = ModelConfiguration(schema: schema, url: url)
        } else {
            config = ModelConfiguration(schema: schema, isStoredInMemoryOnly: inMemory)
        }
        return try ModelContainer(for: schema, migrationPlan: RitmMigrationPlan.self, configurations: [config])
    }
}
