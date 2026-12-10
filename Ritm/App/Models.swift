import Foundation
import SwiftData

/// Задача в базе. Логика переходов живёт в TaskRules и работает со снимками (TaskSnapshot).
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
    }

    var status: TaskStatus { TaskStatus(rawValue: statusRaw) ?? .backlog }

    var snapshot: TaskSnapshot {
        var soft: SoftPeriod?
        if let k = softKindRaw.flatMap(SoftKind.init(rawValue:)), let s = softStart { soft = SoftPeriod(kind: k, start: s) }
        return TaskSnapshot(id: id, title: title, notes: notes, status: status, startAt: startAt, dueAt: dueAt,
                            soft: soft, takenAt: takenAt, completedAt: completedAt,
                            createdAt: createdAt, updatedAt: updatedAt)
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
    }
}

// MARK: - Версии схемы

/// Правило: любое изменение моделей = новая версия схемы (SchemaV2…) + шаг в RitmMigrationPlan.
enum SchemaV1: VersionedSchema {
    static var versionIdentifier = Schema.Version(1, 0, 0)
    static var models: [any PersistentModel.Type] { [TaskItem.self] }
}

enum RitmMigrationPlan: SchemaMigrationPlan {
    static var schemas: [any VersionedSchema.Type] { [SchemaV1.self] }
    static var stages: [MigrationStage] { [] }
}

enum Persistence {
    @MainActor
    static func makeContainer(inMemory: Bool) throws -> ModelContainer {
        let schema = Schema(versionedSchema: SchemaV1.self)
        let config = ModelConfiguration(schema: schema, isStoredInMemoryOnly: inMemory)
        return try ModelContainer(for: schema, migrationPlan: RitmMigrationPlan.self, configurations: [config])
    }
}
