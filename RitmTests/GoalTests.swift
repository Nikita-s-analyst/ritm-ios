import XCTest
import SwiftData
@testable import Ritm

final class GoalRulesTests: XCTestCase {
    func goal(_ closed: Int = 0, of total: Int = 3) -> GoalSnapshot {
        GoalSnapshot(title: "Цель", stages: (0..<total).map {
            StageSnapshot(title: "Этап \($0 + 1)", condition: "условие", closedAt: $0 < closed ? T.at(10) : nil)
        })
    }

    func testProgressAndCurrent() {
        let g = goal(1, of: 4)
        XCTAssertEqual(g.closedCount, 1)
        XCTAssertEqual(g.progress, 0.25)
        XCTAssertEqual(g.currentIndex, 1)
        XCTAssertEqual(g.lastClosedIndex, 0)
        XCTAssertEqual(g.number(of: g.stages[2].id), 3)
    }

    func testCloseSequentially() throws {
        var g = goal(0, of: 2)
        g = try GoalRules.closeCurrent(g, now: T.at(12))
        XCTAssertTrue(g.stages[0].isClosed)
        XCTAssertFalse(g.stages[1].isClosed)
        XCTAssertNil(g.completedAt)
        g = try GoalRules.closeCurrent(g, now: T.at(13))
        XCTAssertEqual(g.completedAt, T.at(13), "закрыт последний этап — цель выполнена")
        XCTAssertThrowsError(try GoalRules.closeCurrent(g)) { XCTAssertEqual($0 as? GoalError, .nothingToClose) }
    }

    func testReopenOnlyLastAndUncompletes() throws {
        var g = goal(3, of: 3)
        g.completedAt = T.at(11)
        g = try GoalRules.reopenLast(g)
        XCTAssertFalse(g.stages[2].isClosed)
        XCTAssertTrue(g.stages[1].isClosed)
        XCTAssertNil(g.completedAt, "открыл этап — цель снова в работе")
        XCTAssertThrowsError(try GoalRules.reopenLast(goal(0))) { XCTAssertEqual($0 as? GoalError, .nothingToReopen) }
    }

    func testValidate() {
        XCTAssertThrowsError(try GoalRules.validate(GoalSnapshot(title: " ", stages: [StageSnapshot(title: "А")])))
        XCTAssertThrowsError(try GoalRules.validate(GoalSnapshot(title: "Ц", stages: []))) { XCTAssertEqual($0 as? GoalError, .noStages) }
        var bad = goal(0, of: 3)
        bad.stages[1].closedAt = T.at(10)
        XCTAssertThrowsError(try GoalRules.validate(bad)) { XCTAssertEqual($0 as? GoalError, .closedOutOfOrder) }
        XCTAssertNoThrow(try GoalRules.validate(goal(2, of: 3)))
    }

    func testNormalizedSetsCompletion() {
        let all = GoalRules.normalized(goal(3, of: 3), now: T.at(15))
        XCTAssertEqual(all.completedAt, T.at(10))
        var partial = goal(1, of: 3)
        partial.completedAt = T.at(10)
        XCTAssertNil(GoalRules.normalized(partial).completedAt)
    }

    func testLinkAndLabel() throws {
        let g = goal(1, of: 3)
        XCTAssertNoThrow(try GoalRules.checkLink(goalID: g.id, stageID: g.stages[1].id, goals: [g]))
        XCTAssertNoThrow(try GoalRules.checkLink(goalID: g.id, stageID: nil, goals: [g]))
        XCTAssertThrowsError(try GoalRules.checkLink(goalID: nil, stageID: g.stages[1].id, goals: [g]))
        XCTAssertThrowsError(try GoalRules.checkLink(goalID: g.id, stageID: UUID(), goals: [g]))
        XCTAssertEqual(GoalRules.label(goalID: g.id, stageID: g.stages[1].id, goals: [g]), "◎ Цель · этап 2")
        XCTAssertEqual(GoalRules.label(goalID: g.id, stageID: nil, goals: [g]), "◎ Цель")
        XCTAssertNil(GoalRules.label(goalID: nil, stageID: nil, goals: [g]))
    }
}

final class GoalImportTests: XCTestCase {
    func json(_ s: String) -> Data { Data(s.utf8) }

    func testGoalsWithTasksByTitleAndStage() throws {
        let data = json("""
        {"schema":2,"goals":[{"title":"Ритм 1.0","stages":[
            {"title":"Пинки","condition":"работают","closed":true},
            {"title":"Цели","condition":"есть экран"},
            {"title":"Виджет"}]}],
         "tasks":[
            {"title":"Экран целей","status":"backlog","goal":"ритм 1.0","stage":2},
            {"title":"Просто цель","status":"backlog","goal":"Ритм 1.0"}]}
        """)
        let plan = try TaskImporter.plan(data, existing: [], existingGoals: [], now: T.at(12), T.cal).get()
        XCTAssertEqual(plan.goals.count, 1)
        let g = plan.goals[0]
        XCTAssertEqual(g.closedCount, 1)
        XCTAssertEqual(g.stages[0].closedAt, T.at(12))
        XCTAssertEqual(plan.upserts[0].goalID, g.id)
        XCTAssertEqual(plan.upserts[0].stageID, g.stages[1].id)
        XCTAssertEqual(plan.upserts[1].goalID, g.id)
        XCTAssertNil(plan.upserts[1].stageID)
    }

    func testTaskLinksToExistingGoal() throws {
        let existing = GoalSnapshot(title: "Английский", stages: [StageSnapshot(title: "А"), StageSnapshot(title: "Б")])
        let data = json(#"{"schema":2,"tasks":[{"title":"Созвон","status":"backlog","goal":"Английский","stage":2}]}"#)
        let plan = try TaskImporter.plan(data, existing: [], existingGoals: [existing]).get()
        XCTAssertEqual(plan.upserts[0].stageID, existing.stages[1].id)
        XCTAssertTrue(plan.goals.isEmpty)
    }

    func testErrors() {
        func fails(_ s: String, _ needle: String, file: StaticString = #filePath, line: UInt = #line) {
            guard case .failure(let f) = TaskImporter.plan(json(s), existing: []) else { return XCTFail("должно упасть", file: file, line: line) }
            XCTAssertTrue(f.messages.joined(separator: "\n").contains(needle), f.messages.joined(separator: "\n"), file: file, line: line)
        }
        fails(#"{"schema":2,"tasks":[{"title":"А","status":"backlog","goal":"Нет такой"}]}"#, "не найдена")
        fails(#"{"schema":2,"goals":[{"title":"Ц","stages":[{"title":"1"}]}],"tasks":[{"title":"А","status":"backlog","goal":"Ц","stage":5}]}"#, "нет этапа 5")
        fails(#"{"schema":2,"tasks":[{"title":"А","status":"backlog","stage":1}]}"#, "без goal")
        fails(#"{"schema":2,"goals":[{"title":"Ц","stages":[]}]}"#, "хотя бы один этап")
        fails(#"{"schema":2,"goals":[{"title":"Ц","stages":[{"title":"1"},{"title":"2","closed":true}]}]}"#, "по порядку")
        fails(#"{"schema":1,"goals":[{"title":"Ц","stages":[{"title":"1"}]}]}"#, "schema 2")
    }

    func testExportRoundTripWithGoals() throws {
        let g = GoalSnapshot(title: "Ритм", stages: [StageSnapshot(title: "Пинки", condition: "работают", closedAt: T.at(10)),
                                                    StageSnapshot(title: "Цели")], createdAt: T.at(9))
        let t = TaskSnapshot(title: "Экран", status: .backlog, createdAt: T.at(9, 30), goalID: g.id, stageID: g.stages[1].id)
        let data = try TaskExporter.export([t], goals: [g], timeZone: RitmCalendar.moscow)
        let text = String(decoding: data, as: UTF8.self)
        XCTAssertTrue(text.contains("\"schema\" : 3"), text)
        XCTAssertTrue(text.contains("\"stage\" : 2"), text)
        let plan = try TaskImporter.plan(data, existing: [t], existingGoals: [g], now: T.at(12), T.cal).get()
        XCTAssertEqual(plan.goals, [g])
        XCTAssertEqual(plan.upserts[0].goalID, g.id)
        XCTAssertEqual(plan.upserts[0].stageID, g.stages[1].id)
    }
}

/// База версии 1 (до целей) открывается новой версией без потерь
final class MigrationTests: XCTestCase {
    @MainActor
    func testV1StoreOpensInV2() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let url = dir.appendingPathComponent("ritm.store")
        let id = UUID()
        do {
            let schema = Schema(versionedSchema: SchemaV1.self)
            let container = try ModelContainer(for: schema, configurations: [ModelConfiguration(schema: schema, url: url)])
            let ctx = ModelContext(container)
            let old = SchemaV1.TaskItem(id: id, title: "Старая задача", statusRaw: "todo", createdAt: T.at(9))
            old.startAt = T.at(15)
            old.dueAt = T.at(16)
            old.notes = "заметка"
            ctx.insert(old)
            try ctx.save()
        }
        let container = try Persistence.makeContainer(inMemory: false, url: url)
        let items = try container.mainContext.fetch(FetchDescriptor<TaskItem>())
        XCTAssertEqual(items.count, 1)
        let t = items[0].snapshot
        XCTAssertEqual(t.id, id)
        XCTAssertEqual(t.title, "Старая задача")
        XCTAssertEqual(t.notes, "заметка")
        XCTAssertEqual(t.status, .todo)
        XCTAssertEqual(t.startAt, T.at(15))
        XCTAssertNil(t.goalID)
        XCTAssertEqual(try container.mainContext.fetch(FetchDescriptor<GoalItem>()).count, 0)
    }

    @MainActor
    func testV2StoreOpensInV3() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let url = dir.appendingPathComponent("ritm.store")
        let goal = GoalSnapshot(title: "Цель V2", stages: [StageSnapshot(title: "1", closedAt: T.at(8)), StageSnapshot(title: "2")],
                                createdAt: T.at(7))
        let task = TaskSnapshot(title: "Задача V2", notes: "заметка", status: .done, startAt: T.at(9), dueAt: T.at(10),
                                completedAt: T.at(10), createdAt: T.at(8), goalID: goal.id, stageID: goal.stages[1].id)
        do {
            let schema = Schema(versionedSchema: SchemaV2.self)
            let container = try ModelContainer(for: schema, configurations: [ModelConfiguration(schema: schema, url: url)])
            let ctx = ModelContext(container)
            ctx.insert(SchemaV2.GoalItem(goal))
            ctx.insert(SchemaV2.TaskItem(task))
            try ctx.save()
        }
        let container = try Persistence.makeContainer(inMemory: false, url: url)
        let items = try container.mainContext.fetch(FetchDescriptor<TaskItem>())
        XCTAssertEqual(items.count, 1)
        let t = items[0].snapshot
        XCTAssertEqual(t.id, task.id)
        XCTAssertEqual(t.title, "Задача V2")
        XCTAssertEqual(t.notes, "заметка")
        XCTAssertEqual(t.status, .done)
        XCTAssertEqual(t.completedAt, T.at(10))
        XCTAssertEqual(t.goalID, goal.id)
        XCTAssertEqual(t.stageID, goal.stages[1].id)
        XCTAssertEqual(t.result, "", "новое поле — пустое")
        XCTAssertEqual(t.checklist, [])
        let goals = try container.mainContext.fetch(FetchDescriptor<GoalItem>())
        XCTAssertEqual(goals.count, 1)
        let g = goals[0].snapshot
        XCTAssertEqual(g.title, "Цель V2")
        XCTAssertEqual(g.stages.map(\.title), ["1", "2"])
        XCTAssertEqual(g.closedCount, 1)
        XCTAssertNil(g.color, "цвет не выбран — будет автоматический")
        XCTAssertEqual(g.displayColor, GoalColor.auto(for: goal.id))
    }

    @MainActor
    func testV3FieldsRoundTrip() throws {
        let container = try Persistence.makeContainer(inMemory: true)
        let store = TaskStore(context: container.mainContext)
        let g = try store.createGoal(GoalSnapshot(title: "Цель", stages: [StageSnapshot(title: "1")], color: .teal))
        XCTAssertEqual(store.goal(g.id)?.color, .teal)
        let t = try store.create(TaskSnapshot(title: "А", status: .backlog,
                                              checklist: [CheckItem(text: "раз"), CheckItem(text: "два", done: true)]))
        XCTAssertEqual(store.snapshot(t.id)?.checklist.map(\.text), ["раз", "два"])
        XCTAssertEqual(store.snapshot(t.id)?.checkedCount, 1)
        try store.toggleCheck(t.id, item: store.snapshot(t.id)!.checklist[0].id)
        XCTAssertEqual(store.snapshot(t.id)?.checkedCount, 2)
        try store.setResult(t.id, "Сделал")
        XCTAssertEqual(store.snapshot(t.id)?.result, "Сделал")
    }

    @MainActor
    func testStoreGoalLifecycle() throws {
        let container = try Persistence.makeContainer(inMemory: true)
        let store = TaskStore(context: container.mainContext)
        let g = try store.createGoal(GoalSnapshot(title: "Цель", stages: [StageSnapshot(title: "1"), StageSnapshot(title: "2")]))
        let t = try store.create(TaskSnapshot(title: "Задача", status: .backlog, goalID: g.id, stageID: g.stages[1].id))
        try store.closeStage(g.id)
        try store.closeStage(g.id)
        XCTAssertTrue(store.goal(g.id)!.isCompleted)
        try store.reopenStage(g.id)
        XCTAssertFalse(store.goal(g.id)!.isCompleted)
        // удалили этап — задача остаётся в цели без этапа
        var edited = store.goal(g.id)!
        edited.stages.removeLast()
        try store.updateGoal(edited)
        XCTAssertEqual(store.snapshot(t.id)?.goalID, g.id)
        XCTAssertNil(store.snapshot(t.id)?.stageID)
        // удалили цель — задача остаётся обычной
        store.deleteGoal(g.id)
        XCTAssertNil(store.snapshot(t.id)?.goalID)
        XCTAssertEqual(store.snapshots().count, 1)
        // привязка к чужому этапу — ошибка
        XCTAssertThrowsError(try store.create(TaskSnapshot(title: "Б", status: .backlog, goalID: UUID(), stageID: UUID())))
    }
}

final class GoalDeleteWithTasksTests: XCTestCase {
    @MainActor
    func testDeleteGoalWithTasksRemovesOnlyItsTasks() throws {
        let container = try Persistence.makeContainer(inMemory: true)
        let store = TaskStore(context: container.mainContext)
        let g = try store.createGoal(GoalSnapshot(title: "Цель", stages: [StageSnapshot(title: "1")]))
        let other = try store.createGoal(GoalSnapshot(title: "Другая", stages: [StageSnapshot(title: "1")]))
        _ = try store.create(TaskSnapshot(title: "А", status: .backlog, goalID: g.id, stageID: g.stages[0].id))
        _ = try store.create(TaskSnapshot(title: "Б", status: .done, completedAt: Date(), goalID: g.id))
        let keep = try store.create(TaskSnapshot(title: "Чужая", status: .backlog, goalID: other.id))
        let free = try store.create(TaskSnapshot(title: "Без цели", status: .backlog))
        XCTAssertEqual(store.taskCount(goal: g.id), 2)

        var changed: [TaskSnapshot]?
        store.onChange = { changed = $0 }
        store.deleteGoal(g.id, withTasks: true)

        XCTAssertNil(store.goal(g.id))
        XCTAssertEqual(Set(store.snapshots().map(\.id)), [keep.id, free.id], "удалены только задачи этой цели, включая выполненную")
        XCTAssertEqual(store.snapshot(keep.id)?.goalID, other.id)
        XCTAssertEqual(changed?.count, 2, "после удаления пинки пересчитываются по оставшимся задачам")
    }

    func testPlural() {
        XCTAssertEqual([1, 2, 5, 11, 12, 21, 22, 25, 111].map { plural($0, "задача", "задачи", "задач") },
                       ["задача", "задачи", "задач", "задач", "задач", "задача", "задачи", "задач", "задач"])
    }
}
