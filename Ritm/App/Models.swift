import Foundation
import SwiftData

// Модели базы. Каждая версия схемы — своя копия моделей внутри SchemaVn.
// Правило: изменил модель — заведи SchemaV(n+1), добавь шаг в RitmMigrationPlan
// и проверь тестом MigrationTests, что база прошлой версии открывается без потерь.

typealias TaskItem = SchemaV2.TaskItem
typealias GoalItem = SchemaV2.GoalItem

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

enum RitmMigrationPlan: SchemaMigrationPlan {
    static var schemas: [any VersionedSchema.Type] { [SchemaV1.self, SchemaV2.self] }
    static var stages: [MigrationStage] {
        // V1 → V2: новые необязательные поля у задачи и новая таблица целей — данные переносятся как есть
        [.lightweight(fromVersion: SchemaV1.self, toVersion: SchemaV2.self)]
    }
}

enum Persistence {
    /// url — для тестов миграции; nil — стандартное место базы
    @MainActor
    static func makeContainer(inMemory: Bool, url: URL? = nil) throws -> ModelContainer {
        let schema = Schema(versionedSchema: SchemaV2.self)
        let config: ModelConfiguration
        if let url {
            config = ModelConfiguration(schema: schema, url: url)
        } else {
            config = ModelConfiguration(schema: schema, isStoredInMemoryOnly: inMemory)
        }
        return try ModelContainer(for: schema, migrationPlan: RitmMigrationPlan.self, configurations: [config])
    }
}
