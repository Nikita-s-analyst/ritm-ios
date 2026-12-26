import XCTest
@testable import Ritm

/// Общие помощники: московское время, фиксированные даты
enum T {
    static var cal: Calendar {
        var c = RitmCalendar.calendar
        c.timeZone = RitmCalendar.moscow
        return c
    }

    /// 2026-12-10 (четверг) в hh:mm по Москве + смещение дней
    static func at(_ h: Int, _ m: Int = 0, day: Int = 0) -> Date {
        var c = DateComponents()
        c.year = 2026; c.month = 12; c.day = 10 + day; c.hour = h; c.minute = m
        return cal.date(from: c)!
    }

    static func todo(_ title: String = "Задача", start: Date, due: Date, created: Date = at(9)) -> TaskSnapshot {
        TaskSnapshot(title: title, status: .todo, startAt: start, dueAt: due, createdAt: created)
    }

    static func doing(_ title: String = "В работе", start: Date, due: Date) -> TaskSnapshot {
        TaskSnapshot(title: title, status: .doing, startAt: start, dueAt: due, takenAt: start, createdAt: at(8))
    }
}

final class RulesTests: XCTestCase {
    func testValidateRequiresTimesForTodo() {
        let t = TaskSnapshot(title: "А", status: .todo)
        XCTAssertThrowsError(try TaskRules.validate(t)) { XCTAssertEqual($0 as? RuleError, .timesRequired) }
    }

    func testValidateDueAfterStart() {
        let t = T.todo(start: T.at(15), due: T.at(15))
        XCTAssertThrowsError(try TaskRules.validate(t)) { XCTAssertEqual($0 as? RuleError, .dueNotAfterStart) }
    }

    func testValidateEmptyTitle() {
        let t = TaskSnapshot(title: "   ", status: .backlog)
        XCTAssertThrowsError(try TaskRules.validate(t)) { XCTAssertEqual($0 as? RuleError, .emptyTitle) }
    }

    func testSoftOnlyForBacklog() {
        var t = T.todo(start: T.at(15), due: T.at(16))
        t.soft = .week(containing: T.at(12), T.cal)
        XCTAssertThrowsError(try TaskRules.validate(t)) { XCTAssertEqual($0 as? RuleError, .softOnlyForBacklog) }
    }

    func testTakeWhenFree() throws {
        let t = T.todo(start: T.at(15), due: T.at(16))
        let n = try TaskRules.take(t, all: [t], now: T.at(15, 2))
        XCTAssertEqual(n.status, .doing)
        XCTAssertEqual(n.takenAt, T.at(15, 2))
        XCTAssertEqual(n.startAt, T.at(15, 2), "старт = когда взял")
        XCTAssertEqual(n.dueAt, T.at(16), "конец не меняется")
    }

    func testTakeEarlyMovesStartKeepsEnd() throws {
        let t = T.todo(start: T.at(15), due: T.at(16))
        let n = try TaskRules.take(t, all: [t], now: T.at(14, 40))
        XCTAssertEqual(n.startAt, T.at(14, 40))
        XCTAssertEqual(n.dueAt, T.at(16))
    }

    func testTakeAfterPlannedEndKeepsDuration() throws {
        // план 15:00–15:30, взял в 15:40 — конец сдвигается, длительность 30 мин сохраняется
        let t = T.todo(start: T.at(15), due: T.at(15, 30))
        let n = try TaskRules.take(t, all: [t], now: T.at(15, 40))
        XCTAssertEqual(n.startAt, T.at(15, 40))
        XCTAssertEqual(n.dueAt, T.at(16, 10))
        XCTAssertNoThrow(try TaskRules.validate(n))
    }

    func testOnlyOneInProgress() {
        let cur = T.doing(start: T.at(14), due: T.at(15))
        let t = T.todo(start: T.at(15), due: T.at(16))
        XCTAssertThrowsError(try TaskRules.take(t, all: [cur, t], now: T.at(15))) {
            XCTAssertEqual($0 as? RuleError, .anotherInProgress(cur.id))
        }
    }

    func testTakeOnlyFromTodo() {
        let b = TaskSnapshot(title: "Б", status: .backlog)
        XCTAssertThrowsError(try TaskRules.take(b, all: [b]))
    }

    func testComplete() throws {
        let cur = T.doing(start: T.at(14), due: T.at(15))
        let n = try TaskRules.complete(cur, now: T.at(14, 30))
        XCTAssertEqual(n.status, .done)
        XCTAssertEqual(n.completedAt, T.at(14, 30))
        XCTAssertEqual(n.startAt, T.at(14))
        XCTAssertEqual(n.dueAt, T.at(14, 30), "конец = когда нажал «Готово»")
    }

    func testCompleteLateMovesEnd() throws {
        let cur = T.doing(start: T.at(14), due: T.at(15))
        let n = try TaskRules.complete(cur, now: T.at(15, 20))
        XCTAssertEqual(n.dueAt, T.at(15, 20))
    }

    func testCompleteTodoWithoutTaking() throws {
        // закрыл из списка, не беря в работу: старт не трогаем, конец = сейчас
        let t = T.todo(start: T.at(10), due: T.at(11))
        let n = try TaskRules.complete(t, now: T.at(12))
        XCTAssertEqual(n.startAt, T.at(10))
        XCTAssertEqual(n.dueAt, T.at(12))
        // закрыл раньше планового старта — старт тоже = сейчас
        let early = try TaskRules.complete(T.todo(start: T.at(15), due: T.at(16)), now: T.at(14))
        XCTAssertEqual(early.startAt, T.at(14))
        XCTAssertEqual(early.dueAt, T.at(14))
    }

    func testReturnToTodoKeepsDuration() throws {
        let cur = T.doing(start: T.at(14), due: T.at(14, 40))
        let n = try TaskRules.returnToTodo(cur, newStart: T.at(18), now: T.at(15))
        XCTAssertEqual(n.status, .todo)
        XCTAssertEqual(n.startAt, T.at(18))
        XCTAssertEqual(n.dueAt, T.at(18, 40))
        XCTAssertNil(n.takenAt)
    }

    func testSnoozeTodoShiftsBothFromNow() throws {
        // начать было в 15:00, сейчас 15:10 — «+15 минут» = начать в 15:25, длительность 1 ч сохраняется
        let t = T.todo(start: T.at(15), due: T.at(16))
        let n = try TaskRules.snooze(t, by: 15 * 60, now: T.at(15, 10))
        XCTAssertEqual(n.startAt, T.at(15, 25))
        XCTAssertEqual(n.dueAt, T.at(16, 25))
    }

    func testSnoozeTodoInFutureShiftsFromStart() throws {
        let t = T.todo(start: T.at(15), due: T.at(16))
        let n = try TaskRules.snooze(t, by: 3600, now: T.at(12))
        XCTAssertEqual(n.startAt, T.at(16))
        XCTAssertEqual(n.dueAt, T.at(17))
    }

    func testSnoozeDoingShiftsOnlyDue() throws {
        let cur = T.doing(start: T.at(14), due: T.at(14, 40))
        let n = try TaskRules.snooze(cur, by: 15 * 60, now: T.at(15, 3))
        XCTAssertEqual(n.startAt, T.at(14))
        XCTAssertEqual(n.dueAt, T.at(15, 18))
    }

    func testScheduleFromBacklogClearsSoft() throws {
        let b = TaskSnapshot(title: "Б", status: .backlog, soft: .week(containing: T.at(12), T.cal))
        let n = try TaskRules.schedule(b, start: T.at(18), due: T.at(19))
        XCTAssertEqual(n.status, .todo)
        XCTAssertNil(n.soft)
    }

    func testToBacklogClearsTimes() {
        let t = T.todo(start: T.at(15), due: T.at(16))
        let n = TaskRules.toBacklog(t, soft: nil)
        XCTAssertNil(n.startAt)
        XCTAssertNil(n.dueAt)
        XCTAssertEqual(n.status, .backlog)
    }

    func testArchiveAfter24h() {
        var t = TaskSnapshot(title: "Г", status: .done, completedAt: T.at(12))
        XCTAssertFalse(t.isArchived(now: T.at(11, 59, day: 1)))
        XCTAssertTrue(t.isArchived(now: T.at(12, 0, day: 1)))
        t.status = .todo
        XCTAssertFalse(t.isArchived(now: T.at(12, day: 5)))
    }

    func testDefaultTimesNextHour() {
        let (s, d) = TaskRules.defaultTimes(now: T.at(14, 25), T.cal)
        XCTAssertEqual(s, T.at(15))
        XCTAssertEqual(d, T.at(16))
    }
}

final class SoftPeriodTests: XCTestCase {
    func testWeekStartsMonday() {
        let w = SoftPeriod.week(containing: T.at(12), T.cal)   // четверг 10 декабря
        XCTAssertEqual(T.cal.component(.day, from: w.start), 7)
        XCTAssertEqual(RitmCalendar.weekdayIndex(w.start, T.cal), 0)
    }

    func testLabels() {
        let now = T.at(12)
        XCTAssertEqual(SoftPeriod.week(containing: now, T.cal).label(now: now, T.cal), "эта неделя")
        XCTAssertEqual(SoftPeriod.week(containing: T.at(12, day: 7), T.cal).label(now: now, T.cal), "след. неделя")
        XCTAssertEqual(SoftPeriod.month(containing: now, T.cal).label(now: now, T.cal), "декабрь")
        XCTAssertEqual(SoftPeriod.month(containing: T.at(12, day: 30), T.cal).label(now: now, T.cal), "январь 2027")
    }

    func testPeriodDoesNotDriftWithTime() {
        // «эта неделя» сохранена как дата: через неделю это уже «прошлая неделя»
        let soft = SoftPeriod.week(containing: T.at(12), T.cal)
        XCTAssertEqual(soft.label(now: T.at(12, day: 7), T.cal), "прошлая неделя")
        XCTAssertTrue(soft.isPast(now: T.at(12, day: 7), T.cal))
    }
}

final class QuietHoursTests: XCTestCase {
    let q = QuietHours()

    func testQuietAtNight() {
        XCTAssertTrue(q.isQuiet(T.at(0, 0)))
        XCTAssertTrue(q.isQuiet(T.at(7, 59)))
        XCTAssertFalse(q.isQuiet(T.at(8, 0)))
        XCTAssertFalse(q.isQuiet(T.at(23, 59)))
    }

    func testNextAllowedIs8am() {
        XCTAssertEqual(q.nextAllowed(after: T.at(3, 15)), T.at(8))
        XCTAssertEqual(q.nextAllowed(after: T.at(12)), T.at(12))
    }
}

final class NagPlannerTests: XCTestCase {
    let planner = NagPlanner()

    func testNoTasksNoNags() {
        XCTAssertTrue(planner.plan(tasks: [], now: T.at(12)).isEmpty)
        let b = TaskSnapshot(title: "Б", status: .backlog)
        XCTAssertTrue(planner.plan(tasks: [b], now: T.at(12)).isEmpty, "бэклог не пинает")
    }

    func testEveryMinuteFromStart() {
        let t = T.todo(start: T.at(15), due: T.at(17))
        let nags = planner.plan(tasks: [t], now: T.at(14, 30))
        XCTAssertEqual(nags.count, 60)
        XCTAssertEqual(nags.first?.fireDate, T.at(15))
        XCTAssertEqual(nags[1].fireDate, T.at(15, 1))
        XCTAssertEqual(nags.last?.fireDate, T.at(15, 59))
        XCTAssertTrue(nags.allSatisfy { $0.kind == .start && $0.taskID == t.id })
        XCTAssertTrue(nags.last!.isLastInQueue, "очередь обрезана — последний просит открыть приложение")
        XCTAssertFalse(nags[0].isLastInQueue)
    }

    func testAlreadyBurningStartsNextMinute() {
        let t = T.todo(start: T.at(15), due: T.at(17))
        let nags = planner.plan(tasks: [t], now: T.at(15, 10, day: 0).addingTimeInterval(20))
        XCTAssertEqual(nags.first?.fireDate, T.at(15, 11))
    }

    func testCapacityRespected() {
        var p = planner
        p.capacity = 5
        let t = T.todo(start: T.at(15), due: T.at(17))
        XCTAssertEqual(p.plan(tasks: [t], now: T.at(14)).count, 5)
    }

    func testDoingGetsSingleDueNag() {
        let cur = T.doing(start: T.at(14), due: T.at(16))
        let nags = planner.plan(tasks: [cur], now: T.at(14, 30))
        XCTAssertEqual(nags.count, 1, "по концу — один пинок, не каждую минуту")
        XCTAssertEqual(nags.first?.fireDate, T.at(16))
        XCTAssertEqual(nags.first?.kind, .due)
    }

    func testPastDueDoesNotNagAgain() {
        // конец прошёл — пинок уже был; дальше пинают только задачи по старту
        let cur = T.doing(start: T.at(14), due: T.at(15))
        let t = T.todo("Следующая", start: T.at(15), due: T.at(16))
        let nags = planner.plan(tasks: [cur, t], now: T.at(15, 5))
        XCTAssertFalse(nags.contains { $0.taskID == cur.id })
        XCTAssertEqual(nags.first?.taskID, t.id)
        XCTAssertEqual(nags.first?.othersCount, 0)
        XCTAssertTrue(planner.plan(tasks: [cur], now: T.at(15, 5)).isEmpty)
    }

    func testDueNagAlongsideStartNags() {
        let cur = T.doing(start: T.at(14), due: T.at(15, 30))
        let t = T.todo("Следующая", start: T.at(15), due: T.at(16))
        let nags = planner.plan(tasks: [cur, t], now: T.at(14, 50))
        XCTAssertEqual(nags.filter { $0.kind == .start }.count, 60)
        let due = nags.filter { $0.kind == .due }
        XCTAssertEqual(due.count, 1)
        XCTAssertEqual(due.first?.fireDate, T.at(15, 30))
        XCTAssertEqual(nags.map(\.fireDate), nags.map(\.fireDate).sorted(), "по порядку времени")
    }

    func testDueNagAtNightMovesTo8() {
        let cur = T.doing(start: T.at(23), due: T.at(1, day: 1))
        let nags = planner.plan(tasks: [cur], now: T.at(23, 30))
        XCTAssertEqual(nags.first?.fireDate, T.at(8, day: 1))
    }

    func testEarliestStartFirst() {
        let a = T.todo("A", start: T.at(15, 10), due: T.at(16))
        let b = T.todo("B", start: T.at(15), due: T.at(16))
        let nags = planner.plan(tasks: [a, b], now: T.at(15, 20))
        XCTAssertEqual(nags.first?.taskID, b.id)
    }

    func testTakeNeedsAppWhenAnotherDoing() {
        let cur = T.doing(start: T.at(14), due: T.at(18))
        let t = T.todo(start: T.at(15), due: T.at(16))
        let nags = planner.plan(tasks: [cur, t], now: T.at(15, 30))
        XCTAssertEqual(nags.first?.taskID, t.id)
        XCTAssertTrue(nags.first!.takeNeedsApp)
        let alone = planner.plan(tasks: [t], now: T.at(15, 30))
        XCTAssertFalse(alone.first!.takeNeedsApp)
    }

    func testQuietHoursSkipped() {
        // начать в 23:30 — пинки до 23:59, ночью тишина, с 08:00 снова
        let t = T.todo(start: T.at(23, 30), due: T.at(23, 50))
        let nags = planner.plan(tasks: [t], now: T.at(23))
        XCTAssertEqual(nags.count, 60)
        XCTAssertEqual(nags[29].fireDate, T.at(23, 59))
        XCTAssertEqual(nags[30].fireDate, T.at(8, 0, day: 1))
        XCTAssertFalse(nags.contains { QuietHours().isQuiet($0.fireDate) })
    }

    func testStartAtNightFirstNagAt8() {
        let t = T.todo(start: T.at(2, day: 1), due: T.at(3, day: 1))
        let nags = planner.plan(tasks: [t], now: T.at(22))
        XCTAssertEqual(nags.first?.fireDate, T.at(8, day: 1))
    }

    func testJumpsOverGaps() {
        // две задачи далеко друг от друга, capacity больше пинков первой нет — проверяем, что вторая найдена
        var p = planner
        p.capacity = 60
        let a = T.todo("A", start: T.at(10), due: T.at(11))
        let nags = p.plan(tasks: [a], now: T.at(9))
        XCTAssertEqual(nags.first?.fireDate, T.at(10))
        let b = T.todo("B", start: T.at(10, day: 3), due: T.at(11, day: 3))
        let nb = p.plan(tasks: [b], now: T.at(9))
        XCTAssertEqual(nb.first?.fireDate, T.at(10, day: 3))
    }

    func testDoneTasksIgnored() {
        let d = TaskSnapshot(title: "Г", status: .done, startAt: T.at(10), dueAt: T.at(11), completedAt: T.at(11))
        XCTAssertTrue(planner.plan(tasks: [d], now: T.at(12)).isEmpty)
    }

    func testTexts() {
        let cur = T.doing("Почта", start: T.at(14), due: T.at(14, 40))
        let other = T.todo("Kafka", start: T.at(15), due: T.at(16))
        let nag = planner.plan(tasks: [cur, other], now: T.at(14, 30)).first { $0.kind == .due }!
        XCTAssertEqual(NagText.title(nag), "Время вышло")
        XCTAssertEqual(NagText.body(nag, T.cal), "Почта — по плану до 14:40, идёт 40 мин")
        let both = planner.plan(tasks: [other, T.todo("Отчёт", start: T.at(15), due: T.at(16), created: T.at(10))], now: T.at(15, 2)).first!
        XCTAssertEqual(NagText.body(both, T.cal), "Kafka — старт в 15:00, прошло 3 мин · ещё горят: 1")
        let first = planner.plan(tasks: [other], now: T.at(14, 59).addingTimeInterval(30)).first!
        XCTAssertEqual(NagText.title(first), "Пора начинать")
        XCTAssertEqual(NagText.body(first, T.cal), "Kafka — старт в 15:00")
        let later = planner.plan(tasks: [other], now: T.at(15, 2)).first!
        XCTAssertEqual(NagText.body(later, T.cal), "Kafka — старт в 15:00, прошло 3 мин")
        XCTAssertEqual(NagText.minutesText(65), "1 ч 5 мин")
        XCTAssertEqual(NagText.minutesText(120), "2 ч")
    }
}

final class ImportTests: XCTestCase {
    func json(_ s: String) -> Data { Data(s.utf8) }

    func testValidMerge() throws {
        let data = json("""
        {"schema":1,"mode":"merge","tasks":[
          {"title":"Kafka","status":"todo","startAt":"2026-12-11T15:00:00+03:00","dueAt":"2026-12-11T17:30:00+03:00"},
          {"title":"Стоматолог","status":"backlog","soft":{"kind":"week","start":"2026-12-14"}},
          {"title":"Подарки","status":"backlog","soft":{"kind":"month","start":"2026-12-01"}}
        ]}
        """)
        let plan = try TaskImporter.plan(data, existing: [], now: T.at(12), T.cal).get()
        XCTAssertEqual(plan.newCount, 3)
        XCTAssertEqual(plan.upserts[0].startAt, T.at(15, day: 1))
        XCTAssertEqual(plan.upserts[1].soft?.kind, .week)
        XCTAssertEqual(plan.upserts[2].soft?.start, T.cal.date(from: DateComponents(year: 2026, month: 12, day: 1)))
    }

    func testDefaultModeIsMerge() throws {
        let plan = try TaskImporter.plan(json(#"{"schema":1,"tasks":[{"title":"А","status":"backlog"}]}"#), existing: []).get()
        XCTAssertEqual(plan.mode, .merge)
    }

    func testUpdateById() throws {
        let existing = TaskSnapshot(title: "Старое", notes: "заметка", status: .backlog, createdAt: T.at(8))
        let data = json(#"{"schema":1,"tasks":[{"id":"\#(existing.id.uuidString)","title":"Новое","status":"backlog"}]}"#)
        let plan = try TaskImporter.plan(data, existing: [existing]).get()
        XCTAssertEqual(plan.updatedCount, 1)
        XCTAssertEqual(plan.newCount, 0)
        XCTAssertEqual(plan.upserts[0].id, existing.id)
        XCTAssertEqual(plan.upserts[0].title, "Новое")
        XCTAssertEqual(plan.upserts[0].notes, "заметка", "notes не указан — сохраняется старый")
        XCTAssertEqual(plan.upserts[0].createdAt, T.at(8))
    }

    func testTimeWithoutZoneRejected() {
        let data = json(#"{"schema":1,"tasks":[{"title":"А","status":"todo","startAt":"2026-12-11T15:00:00","dueAt":"2026-12-11T16:00:00+03:00"}]}"#)
        guard case .failure(let f) = TaskImporter.plan(data, existing: []) else { return XCTFail("должно упасть") }
        XCTAssertTrue(f.messages.contains { $0.contains("startAt") }, f.messages.joined())
    }

    func testTodoNeedsTimes() {
        let data = json(#"{"schema":1,"tasks":[{"title":"А","status":"todo"}]}"#)
        guard case .failure(let f) = TaskImporter.plan(data, existing: []) else { return XCTFail() }
        XCTAssertTrue(f.messages[0].contains("startAt и dueAt"))
    }

    func testAtomicOnAnyError() {
        let data = json(#"{"schema":1,"tasks":[{"title":"Хорошая","status":"backlog"},{"title":"","status":"backlog"}]}"#)
        guard case .failure(let f) = TaskImporter.plan(data, existing: []) else { return XCTFail("одна ошибка — ничего не импортируем") }
        XCTAssertTrue(f.messages[0].hasPrefix("Задача 2"))
    }

    func testSoftWeekMustBeMonday() {
        let data = json(#"{"schema":1,"tasks":[{"title":"А","status":"backlog","soft":{"kind":"week","start":"2026-12-15"}}]}"#)
        guard case .failure(let f) = TaskImporter.plan(data, existing: [], now: T.at(12), T.cal) else { return XCTFail() }
        XCTAssertTrue(f.messages[0].contains("понедельником"))
    }

    func testSoftOnlyBacklog() {
        let data = json(#"{"schema":1,"tasks":[{"title":"А","status":"todo","startAt":"2026-12-11T15:00:00+03:00","dueAt":"2026-12-11T16:00:00+03:00","soft":{"kind":"week","start":"2026-12-14"}}]}"#)
        guard case .failure = TaskImporter.plan(data, existing: [], now: T.at(12), T.cal) else { return XCTFail() }
    }

    func testTwoDoingRejected() {
        let cur = T.doing(start: T.at(14), due: T.at(15))
        let data = json(#"{"schema":1,"tasks":[{"title":"А","status":"doing","startAt":"2026-12-11T15:00:00+03:00","dueAt":"2026-12-11T16:00:00+03:00"}]}"#)
        guard case .failure(let f) = TaskImporter.plan(data, existing: [cur]) else { return XCTFail() }
        XCTAssertTrue(f.messages[0].contains("в работе"))
        // в режиме replace текущая задача удаляется — значит можно
        let replace = json(#"{"schema":1,"mode":"replace","tasks":[{"title":"А","status":"doing","startAt":"2026-12-11T15:00:00+03:00","dueAt":"2026-12-11T16:00:00+03:00"}]}"#)
        XCTAssertNoThrow(try TaskImporter.plan(replace, existing: [cur]).get())
    }

    func testBadModeAndSchema() {
        guard case .failure = TaskImporter.plan(json(#"{"schema":1,"mode":"upsert","tasks":[{"title":"А","status":"backlog"}]}"#), existing: []) else { return XCTFail() }
        guard case .failure = TaskImporter.plan(json(#"{"schema":99,"tasks":[{"title":"А","status":"backlog"}]}"#), existing: []) else { return XCTFail() }
        guard case .failure = TaskImporter.plan(json("не json"), existing: []) else { return XCTFail() }
    }

    func testExportRoundTrip() throws {
        let tasks = [
            T.todo("Kafka", start: T.at(15), due: T.at(16)),
            TaskSnapshot(title: "Стоматолог", status: .backlog, soft: .week(containing: T.at(12, day: 7), T.cal), createdAt: T.at(9, 1)),
            TaskSnapshot(title: "Готово", status: .done, startAt: T.at(10), dueAt: T.at(11), takenAt: T.at(10), completedAt: T.at(10, 30), createdAt: T.at(9, 2))
        ]
        let data = try TaskExporter.export(tasks, timeZone: RitmCalendar.moscow)
        let text = String(decoding: data, as: UTF8.self)
        XCTAssertTrue(text.contains("2026-12-10T15:00:00+03:00"), text)
        XCTAssertTrue(text.contains("\"start\" : \"2026-12-14\""), text)
        let plan = try TaskImporter.plan(data, existing: tasks, now: T.at(12), T.cal).get()
        XCTAssertEqual(plan.updatedCount, 3)
        XCTAssertEqual(plan.upserts.map(\.title), ["Kafka", "Стоматолог", "Готово"])
        XCTAssertEqual(plan.upserts[1].soft, tasks[1].soft)
        XCTAssertEqual(plan.upserts[2].completedAt, T.at(10, 30))
    }

    func testDocsExampleIsValid() throws {
        // пример из docs/import-format.md лежит в бандле тестов как import-example.json
        let url = try XCTUnwrap(Bundle(for: ImportTests.self).url(forResource: "import-example", withExtension: "json"))
        let plan = try TaskImporter.plan(Data(contentsOf: url), existing: []).get()
        XCTAssertEqual(plan.upserts.count, 3)
    }
}

final class PlanMathTests: XCTestCase {
    func testMonthGridDecember2026() {
        let m = RitmCalendar.startOfMonth(T.at(12), T.cal)
        let grid = PlanMath.monthGrid(m, T.cal)
        XCTAssertEqual(grid.count % 7, 0)
        XCTAssertNil(grid[0], "1 декабря 2026 — вторник, понедельник пустой")
        XCTAssertEqual(T.cal.component(.day, from: grid[1]!), 1)
        XCTAssertEqual(grid.compactMap { $0 }.count, 31)
    }

    func testCountsAndSoft() {
        let cal = T.cal
        let tasks = [
            T.todo(start: T.at(15), due: T.at(16)),
            T.todo(start: T.at(18), due: T.at(19)),
            T.todo(start: T.at(10, day: 1), due: T.at(11, day: 1)),
            TaskSnapshot(title: "Б1", status: .backlog, soft: .week(containing: T.at(12), cal)),
            TaskSnapshot(title: "Б2", status: .backlog, soft: .month(containing: T.at(12), cal)),
            TaskSnapshot(title: "Б3", status: .backlog)
        ]
        XCTAssertEqual(PlanMath.count(on: T.at(0), tasks, cal), 2)
        XCTAssertEqual(PlanMath.count(on: T.at(0, day: 1), tasks, cal), 1)
        let week = RitmCalendar.startOfWeek(T.at(12), cal)
        XCTAssertEqual(PlanMath.softForWeek(week, tasks, cal).map(\.title), ["Б1"])
        let month = RitmCalendar.startOfMonth(T.at(12), cal)
        XCTAssertEqual(Set(PlanMath.softForMonth(month, tasks, cal).map(\.title)), ["Б1", "Б2"])
    }

    func testWeekTitle() {
        XCTAssertEqual(PlanMath.weekTitle(RitmCalendar.startOfWeek(T.at(12), T.cal), T.cal), "7–13 декабря")
        XCTAssertEqual(PlanMath.weekTitle(RitmCalendar.startOfWeek(T.at(12, day: 21), T.cal), T.cal), "28 декабря – 3 января")
    }
}

final class SigningTests: XCTestCase {
    func testParseProvision() {
        let plist = """
        <?xml version="1.0" encoding="UTF-8"?><plist version="1.0"><dict><key>ExpirationDate</key><date>2026-12-17T09:00:00Z</date></dict></plist>
        """
        let data = Data([0x30, 0x82]) + Data(plist.utf8) + Data([0x00, 0x01])
        let d = Signing.expirationDate(fromProvision: data)
        XCTAssertEqual(d, ISO8601DateFormatter().date(from: "2026-12-17T09:00:00Z"))
    }

    func testReminderAndWarning() {
        let expiry = T.at(12, day: 7)
        XCTAssertEqual(Signing.reminderDate(for: expiry, now: T.at(12), T.cal), T.at(10, day: 6))
        XCTAssertNil(Signing.reminderDate(for: expiry, now: T.at(11, day: 6), T.cal))
        XCTAssertFalse(Signing.shouldWarn(expiry, now: T.at(12), T.cal))
        XCTAssertTrue(Signing.shouldWarn(expiry, now: T.at(12, day: 5), T.cal))
    }
}

final class WidgetSnapshotTests: XCTestCase {
    func testPicksCurrentAndEarliestNext() {
        let cur = T.doing("Почта", start: T.at(14), due: T.at(15))
        let later = T.todo("Позже", start: T.at(18), due: T.at(19))
        let sooner = T.todo("Раньше", start: T.at(16), due: T.at(17))
        let s = WidgetBridge.make(from: [later, cur, sooner], now: T.at(15, 30))
        XCTAssertEqual(s.currentTitle, "Почта")
        XCTAssertEqual(s.currentDue, T.at(15))
        XCTAssertEqual(s.nextTitle, "Раньше")
        let data = try! JSONEncoder().encode(s)
        XCTAssertEqual(try JSONDecoder().decode(WidgetSnapshot.self, from: data), s)
    }
}

final class LinksTests: XCTestCase {
    func testFindsLinks() {
        let t = "Смотри https://example.com/a?b=1 и github.com/Nikita-s-analyst/ritm-ios, без ссылки тут"
        let links = Links.find(in: t)
        XCTAssertEqual(links.count, 2)
        XCTAssertEqual(links[0].absoluteString, "https://example.com/a?b=1")
        XCTAssertTrue(Links.find(in: "просто текст").isEmpty)
    }

    func testAttributedMarksOnlyLinks() {
        let a = Links.attributed("до https://example.com после")
        let linked = a.runs.filter { $0.link != nil }
        XCTAssertEqual(linked.count, 1)
        XCTAssertEqual(String(a[linked.first!.range].characters), "https://example.com")
        XCTAssertEqual(String(a.characters), "до https://example.com после")
    }

    func testShort() {
        XCTAssertEqual(Links.short(URL(string: "https://www.example.com/")!), "example.com")
        XCTAssertEqual(Links.short(URL(string: "https://github.com/a/b")!), "github.com/a/b")
    }
}

final class ImportOrderTests: XCTestCase {
    func testFileOrderKept() throws {
        let titles = (1...12).map { "Задача \($0)" }
        let tasks = titles.map { #"{"title":"\#($0)","status":"backlog"}"# }.joined(separator: ",")
        let plan = try TaskImporter.plan(Data(#"{"schema":2,"tasks":[\#(tasks)]}"#.utf8), existing: [], now: T.at(12)).get()
        let created = plan.upserts.map(\.createdAt)
        XCTAssertEqual(Set(created).count, 12, "у каждой задачи своё время создания")
        // перемешали — сортировка возвращает порядок файла
        let restored = plan.upserts.shuffled().sorted(by: TaskOrder.byCreation).map(\.title)
        XCTAssertEqual(restored, titles)
    }

    func testSameStartKeepsFileOrder() throws {
        let tasks = ["А", "Б", "В"].map { #"{"title":"\#($0)","status":"todo","startAt":"2026-12-12T10:00:00+03:00","dueAt":"2026-12-12T11:00:00+03:00"}"# }.joined(separator: ",")
        let plan = try TaskImporter.plan(Data(#"{"schema":2,"tasks":[\#(tasks)]}"#.utf8), existing: [], now: T.at(12)).get()
        XCTAssertEqual(plan.upserts.shuffled().sorted(by: TaskOrder.byStart).map(\.title), ["А", "Б", "В"])
    }
}

final class NowScopeTests: XCTestCase {
    func testTodayIncludesOverdueFromYesterdayAndLateToday() {
        let now = T.at(18)
        let yesterday = T.todo("Вчерашняя", start: T.at(15, day: -1), due: T.at(16, day: -1))
        let late = T.todo("Поздняя", start: T.at(23, 30), due: T.at(0, 30, day: 1))
        let tomorrow = T.todo("Завтрашняя", start: T.at(0, 30, day: 1), due: T.at(1, day: 1))
        let backlog = TaskSnapshot(title: "Бэклог", status: .backlog)
        let shown = NowScope.today([tomorrow, late, backlog, yesterday], now: now, T.cal).map(\.title)
        XCTAssertEqual(shown, ["Вчерашняя", "Поздняя"], "граница — полночь, просрочка остаётся, порядок по началу")
    }

    func testUpcomingLooksIntoFutureDays() {
        let tomorrow = T.todo("Завтрашняя", start: T.at(10, day: 1), due: T.at(11, day: 1))
        let later = T.todo("Через неделю", start: T.at(10, day: 7), due: T.at(11, day: 7))
        XCTAssertEqual(NowScope.upcoming([later, tomorrow])?.title, "Завтрашняя")
        XCTAssertTrue(NowScope.today([later, tomorrow], now: T.at(20), T.cal).isEmpty)
        XCTAssertNil(NowScope.upcoming([TaskSnapshot(title: "Б", status: .backlog)]))
    }
}

final class StrictContractTests: XCTestCase {
    private func fail(_ s: String) -> [String] {
        guard case .failure(let f) = TaskImporter.plan(Data(s.utf8), existing: []) else { XCTFail("должно упасть"); return [] }
        return f.messages
    }

    func testTypoInTaskFieldRejectedWithHint() {
        let m = fail(#"{"schema":2,"tasks":[{"title":"Почта","notse":"x","status":"backlog"}]}"#)
        XCTAssertEqual(m, ["Задача 1 «Почта»: неизвестное поле «notse» — может, notes?"])
    }

    func testUnknownFieldsEverywhere() {
        let m = fail(#"""
        {"schema":2,"priority":1,
         "goals":[{"title":"Ц","emoji":"x","stages":[{"title":"1","deadline":"x"}]}],
         "tasks":[{"title":"А","status":"backlog","soft":{"kind":"week","start":"2026-12-14","end":"x"}}]}
        """#)
        XCTAssertTrue(m.contains("Файл: неизвестное поле «priority»"))
        XCTAssertTrue(m.contains { $0.hasPrefix("Цель 1 «Ц»: неизвестное поле «emoji»") })
        XCTAssertTrue(m.contains { $0.hasPrefix("Цель 1 «Ц», этап 1: неизвестное поле «deadline»") })
        XCTAssertTrue(m.contains { $0.hasPrefix("Задача 1 «А», soft: неизвестное поле «end»") })
    }

    func testNoHintForFarName() {
        XCTAssertNil(TaskImporter.closest("priority", in: TaskImporter.taskKeys))
        XCTAssertEqual(TaskImporter.closest("statu", in: TaskImporter.taskKeys), "status")
    }

    func testExportPassesStrictImport() throws {
        let g = GoalSnapshot(title: "Цель", stages: [StageSnapshot(title: "1", condition: "у", closedAt: T.at(9)), StageSnapshot(title: "2")])
        let tasks = [T.todo("А", start: T.at(10), due: T.at(11)),
                     TaskSnapshot(title: "Б", notes: "н", status: .backlog, soft: .week(containing: T.at(10)), goalID: g.id, stageID: g.stages[1].id)]
        let data = try TaskExporter.export(tasks, goals: [g])
        XCTAssertEqual(TaskImporter.unknownFieldErrors(data), [])
        XCTAssertNoThrow(try TaskImporter.plan(data, existing: [], existingGoals: []).get())
    }

    func testExtractJSONFromClaudeAnswer() throws {
        let text = "Вот JSON:\n```json\n{\"schema\":2,\"tasks\":[{\"title\":\"А\",\"status\":\"backlog\"}]}\n```\nГотово!"
        let data = try XCTUnwrap(TaskImporter.extractJSON(text))
        XCTAssertEqual(try TaskImporter.plan(data, existing: []).get().newCount, 1)
        XCTAssertNil(TaskImporter.extractJSON("тут нет json"))
    }
}

final class Schema3ContractTests: XCTestCase {
    func testImportResultChecklistColor() throws {
        let json = #"""
        {"schema":3,"goals":[{"title":"Цель","color":"teal","stages":[{"title":"1"}]}],
         "tasks":[{"title":"А","status":"done","completedAt":"2026-12-10T12:00:00+03:00","result":"  Готово  ",
                   "checklist":[{"text":"раз"},{"text":"два","done":true}],"goal":"Цель"}]}
        """#
        let plan = try TaskImporter.plan(Data(json.utf8), existing: [], now: T.at(13)).get()
        XCTAssertEqual(plan.goals.first?.color, .teal)
        let t = try XCTUnwrap(plan.upserts.first)
        XCTAssertEqual(t.result, "Готово")
        XCTAssertEqual(t.checklist.map(\.text), ["раз", "два"])
        XCTAssertEqual(t.checklist.map(\.done), [false, true])
    }

    func testBadColorAndEmptyCheckItem() {
        let json = #"{"schema":3,"goals":[{"title":"Ц","color":"red","stages":[{"title":"1"}]}],"tasks":[{"title":"А","status":"backlog","checklist":[{"text":" "}]}]}"#
        guard case .failure(let f) = TaskImporter.plan(Data(json.utf8), existing: []) else { return XCTFail("должно упасть") }
        XCTAssertTrue(f.messages.contains { $0.contains("color «red»") })
        XCTAssertTrue(f.messages.contains { $0.contains("пункта чек-листа 1 нет text") })
    }

    func testMergeKeepsFieldsWhenOmitted() throws {
        let old = TaskSnapshot(title: "А", status: .backlog, result: "итог", checklist: [CheckItem(text: "п")])
        let json = #"{"schema":3,"tasks":[{"id":"\#(old.id.uuidString)","title":"А2","status":"backlog"}]}"#
        let t = try XCTUnwrap(TaskImporter.plan(Data(json.utf8), existing: [old]).get().upserts.first)
        XCTAssertEqual(t.title, "А2")
        XCTAssertEqual(t.result, "итог")
        XCTAssertEqual(t.checklist.map(\.text), ["п"])
    }

    func testExportRoundTripV3() throws {
        let g = GoalSnapshot(title: "Ц", stages: [StageSnapshot(title: "1")], color: .pink)
        let t = TaskSnapshot(title: "А", status: .backlog, goalID: g.id, result: "ok",
                             checklist: [CheckItem(text: "x", done: true)])
        let data = try TaskExporter.export([t], goals: [g])
        let text = String(decoding: data, as: UTF8.self)
        XCTAssertTrue(text.contains("\"schema\" : 3"))
        let plan = try TaskImporter.plan(data, existing: [], existingGoals: []).get()
        XCTAssertEqual(plan.goals.first?.color, .pink)
        XCTAssertEqual(plan.upserts.first?.result, "ok")
        XCTAssertEqual(plan.upserts.first?.checklist.first?.done, true)
    }

    func testAutoColorIsStable() {
        let id = UUID(uuidString: "6F1C2B9E-4A7D-4E21-9B3A-2C5D8E7F1A04")!
        XCTAssertEqual(GoalColor.auto(for: id), GoalColor.auto(for: id))
        XCTAssertFalse(GoalColor.allCases.contains { $0.hex == 0x5B9BFF }, "синий — для задач без цели")
    }
}

final class NotesMarkdownTests: XCTestCase {
    func testListsHeadingsAndInline() {
        let a = NotesMarkdown.render("# План\n- **важно**\n- [ ] купить\n- [x] сделано\n1. первый")
        XCTAssertEqual(String(a.characters), "План\n• важно\n☐ купить\n☑ сделано\n1. первый")
        let bold = a.runs.first { String(a[$0.range].characters) == "важно" }
        XCTAssertEqual(bold?.inlinePresentationIntent, .stronglyEmphasized)
    }

    func testURLWithUnderscoresStaysIntact() {
        let a = NotesMarkdown.render("см. https://example.com/a_b_c и *курсив*")
        XCTAssertEqual(String(a.characters), "см. https://example.com/a_b_c и курсив")
        XCTAssertTrue(a.runs.contains { $0.link?.absoluteString == "https://example.com/a_b_c" })
    }

    func testMarkdownLink() {
        let a = NotesMarkdown.render("[репо](https://github.com/Nikita-s-analyst/ritm-ios)")
        XCTAssertEqual(String(a.characters), "репо")
        XCTAssertEqual(a.runs.first?.link?.host, "github.com")
    }

    func testPlainTextUnchanged() {
        XCTAssertEqual(String(NotesMarkdown.render("просто текст\nвторая строка").characters), "просто текст\nвторая строка")
    }
}

final class DayLoadTests: XCTestCase {
    func testBusyLabelsAndHeat() {
        let tasks = [T.todo("А", start: T.at(10), due: T.at(12)),
                     T.todo("Б", start: T.at(13), due: T.at(17, 15)),
                     TaskSnapshot(title: "Б2", status: .backlog)]
        let busy = DayLoad.busy(on: T.at(0), tasks, T.cal)
        XCTAssertEqual(busy, 6.25 * 3600)
        XCTAssertEqual(DayLoad.label(busy), "плотно")
        XCTAssertEqual(DayLoad.label(2 * 3600), "легко")
        XCTAssertEqual(DayLoad.label(0), "свободно")
        XCTAssertEqual(DayLoad.text(busy), NagText.minutesText(375))
        XCTAssertEqual(DayLoad.short(1.5 * 3600), "1.5 ч")
        XCTAssertEqual(DayLoad.short(6 * 3600), "6 ч")
        XCTAssertEqual(DayLoad.heat(0), 0)
        XCTAssertEqual(DayLoad.heat(20 * 3600), DayLoad.heat(8 * 3600), "выше 8 ч — одинаково ярко")
        XCTAssertLessThan(DayLoad.heat(2 * 3600), DayLoad.heat(6 * 3600))
    }

    func testTimelineLanesAndGaps() {
        let a = T.todo("А", start: T.at(10), due: T.at(11))
        let b = T.todo("Б", start: T.at(10, 30), due: T.at(12))
        let c = T.todo("В", start: T.at(15), due: T.at(16))
        let blocks = Timeline.layout(day: T.at(0), [c, b, a], T.cal)
        XCTAssertEqual(blocks.map(\.task.title), ["А", "Б", "В"])
        XCTAssertEqual(blocks.map(\.lane), [0, 1, 0])
        XCTAssertEqual(blocks.map(\.lanes), [2, 2, 1])
        XCTAssertEqual(Timeline.hours(blocks, day: T.at(0), T.cal), 9...21)
        // вчерашний вечер: окна 12–15 и 16–21, утро до 10 короче полутора часов
        let gaps = Timeline.gaps(blocks, day: T.at(0), now: T.at(8, day: -1), T.cal)
        XCTAssertEqual(gaps, [TimelineGap(start: T.at(12), end: T.at(15)), TimelineGap(start: T.at(16), end: T.at(21))])
        // сегодня в 15:30 — только окно после текущей задачи
        XCTAssertEqual(Timeline.gaps(blocks, day: T.at(0), now: T.at(15, 30), T.cal), [TimelineGap(start: T.at(16), end: T.at(21))])
    }

    func testTimelineExtendsHours() {
        let late = T.todo("Поздно", start: T.at(22), due: T.at(23, 30))
        let blocks = Timeline.layout(day: T.at(0), [late], T.cal)
        XCTAssertEqual(Timeline.hours(blocks, day: T.at(0), T.cal), 9...24)
    }

    func testDayProgress() {
        let now = T.at(14)
        let tasks = [TaskSnapshot(title: "Сделано", status: .done, startAt: T.at(9), dueAt: T.at(10), completedAt: T.at(10)),
                     TaskSnapshot(title: "Вчера сделано", status: .done, completedAt: T.at(10, day: -1)),
                     T.doing(start: T.at(13), due: T.at(15)),
                     T.todo("Позже", start: T.at(16), due: T.at(17, 30)),
                     T.todo("Завтра", start: T.at(10, day: 1), due: T.at(11, day: 1))]
        let p = DayProgress.make(tasks, now: now, T.cal)
        XCTAssertEqual(p.done, 1)
        XCTAssertEqual(p.total, 3)
        XCTAssertEqual(p.remaining, 2.5 * 3600, "час до конца текущей + полтора часа следующей")
    }
}

final class ImportGoalCountTests: XCTestCase {
    func testGoalsNewAndUpdatedCounted() throws {
        let old = GoalSnapshot(title: "Старая", stages: [StageSnapshot(title: "1")])
        let json = #"{"schema":3,"goals":[{"id":"\#(old.id.uuidString)","title":"Старая","stages":[{"title":"1"}]},{"title":"Новая","stages":[{"title":"1"}]}]}"#
        let plan = try TaskImporter.plan(Data(json.utf8), existing: [], existingGoals: [old]).get()
        XCTAssertEqual(plan.newGoals, 1)
        XCTAssertEqual(plan.updatedGoals, 1)
    }

    func testPlainPreviewHasNoMarkup() {
        XCTAssertEqual(NotesMarkdown.plain("**Что знать:** топик\n- *раз*"), "Что знать: топик • раз")
    }
}

final class FormDayTests: XCTestCase {
    func testWindowAroundTask() {
        XCTAssertEqual(FormDay.window(start: T.at(15), due: T.at(16, 30), T.cal), 13...19)
        XCTAssertEqual(FormDay.window(start: T.at(23), due: T.at(23, 30), T.cal), 20...24, "у конца дня — минимум 4 часа, не дальше полуночи")
        XCTAssertEqual(FormDay.window(start: T.at(0, 30), due: T.at(1), T.cal), 0...4)
    }

    func testClashes() {
        let gym = T.todo("Зал", start: T.at(17, 30), due: T.at(19))
        let call = T.todo("Созвон", start: T.at(16), due: T.at(16, 30))
        let done = TaskSnapshot(title: "Было", status: .done, startAt: T.at(17), dueAt: T.at(18), completedAt: T.at(18))
        let backlog = TaskSnapshot(title: "Когда-нибудь", status: .backlog)
        let all = [gym, call, done, backlog]
        let hit = FormDay.clashes(start: T.at(16, 30), due: T.at(18), excluding: nil, all)
        XCTAssertEqual(hit.map(\.title), ["Зал"], "стык 16:30 — не пересечение; выполненные не считаем")
        XCTAssertTrue(FormDay.clashes(start: T.at(17, 30), due: T.at(19), excluding: gym.id, all).isEmpty, "сама с собой не пересекается")
    }

    func testDayTitle() {
        XCTAssertEqual(RitmCalendar.dayTitle(T.at(15), now: T.at(9), T.cal), "Сегодня, чт 10")
        XCTAssertEqual(RitmCalendar.dayTitle(T.at(15, day: 1), now: T.at(9), T.cal), "Завтра, пт 11")
        XCTAssertEqual(RitmCalendar.dayTitle(T.at(15, day: 3), now: T.at(9), T.cal), "Вс 13 декабря")
    }
}
