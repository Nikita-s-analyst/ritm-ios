import XCTest
import SwiftData
@testable import Ritm

final class MoneyTests: XCTestCase {
    func testFormatAndParse() {
        XCTAssertEqual(Money.text(124_000), "1\u{202F}240\u{00A0}₽")
        XCTAssertEqual(Money.text(124_050), "1\u{202F}240,50\u{00A0}₽")
        XCTAssertEqual(Money.text(-38_000), "−380\u{00A0}₽")
        XCTAssertEqual(Money.text(16_500_000, sign: true), "+165\u{202F}000\u{00A0}₽")
        XCTAssertEqual(Money.parse("1240"), 124_000)
        XCTAssertEqual(Money.parse("1240,5"), 124_050)
        XCTAssertEqual(Money.parse("1 240,05"), 124_005)
        XCTAssertNil(Money.parse(""))
        XCTAssertNil(Money.parse("1,2,3"))
        XCTAssertEqual(Money.fromJSON(1240.5), 124_050)
        XCTAssertEqual(Money.toJSON(124_050), 1240.5)
    }

    func testKeypad() {
        var s = ""
        for k in ["0", "1", "2", "4", "0", ",", "5", "5", "5"] { s = Keypad.press(k, to: s) }
        XCTAssertEqual(s, "1240,55", "ведущий ноль съедается, после запятой не больше двух цифр")
        XCTAssertEqual(Keypad.display(s), "1\u{202F}240,55")
        XCTAssertEqual(Keypad.press("⌫", to: s), "1240,5")
        XCTAssertEqual(Keypad.press("000", to: "20"), "20000")
        XCTAssertEqual(Keypad.press(",", to: ""), "0,")
    }
}

final class FinanceMathTests: XCTestCase {
    let food = FinCategory(name: "Еда", color: 0xFACC15, isCustom: false, order: 0)
    let fun = FinCategory(name: "Развлечения", color: 0xF472B6, isCustom: false, order: 1)
    let other = FinCategory(name: "Другое", color: 0x9AA0A8, isCustom: false, order: 6)

    func testFreeIsAllTimeMonthIsMonth() {
        let dec = RitmCalendar.startOfMonth(T.at(12), T.cal)
        let txs = [Transaction(kind: .income, amount: 100_000_00, date: T.at(12, day: -20)),   // ноябрь
                   Transaction(kind: .income, amount: 165_000_00, date: T.at(12)),
                   Transaction(kind: .expense, amount: 1_000_00, categoryID: food.id, date: T.at(13)),
                   Transaction(kind: .expense, amount: 500_00, categoryID: fun.id, date: T.at(13, day: -15))]  // ноябрь
        let goal = UUID()
        let moves = [SavingsMove(goalID: goal, amount: 20_000_00, date: T.at(14)),
                     SavingsMove(goalID: goal, amount: -5_000_00, date: T.at(15))]
        XCTAssertEqual(FinanceMath.balance(txs), 263_500_00)
        XCTAssertEqual(FinanceMath.savedTotal(moves), 15_000_00)
        XCTAssertEqual(FinanceMath.free(txs, moves), 248_500_00, "свободно — за всё время, минус то, что в целях")
        let m = FinanceMath.month(dec, txs, moves, T.cal)
        XCTAssertEqual(m, .init(income: 165_000_00, expense: 1_000_00, savedNet: 15_000_00), "пришло/ушло — только декабрь")
    }

    func testByCategoryAndPercents() {
        let dec = RitmCalendar.startOfMonth(T.at(12), T.cal)
        let lost = UUID()   // удалённая категория → «Другое»
        let txs = [Transaction(kind: .expense, amount: 600, categoryID: food.id, date: T.at(10)),
                   Transaction(kind: .expense, amount: 300, categoryID: fun.id, date: T.at(11)),
                   Transaction(kind: .expense, amount: 100, categoryID: lost, date: T.at(11)),
                   Transaction(kind: .income, amount: 9999, date: T.at(11))]
        let s = FinanceMath.byCategory(dec, txs, [food, fun, other], T.cal)
        XCTAssertEqual(s.map(\.name), ["Еда", "Развлечения", "Другое"])
        XCTAssertEqual(s.map(\.amount), [600, 300, 100])
        XCTAssertEqual(FinanceMath.percents(s), [60, 30, 10])
        let odd = [FinanceMath.Slice(id: nil, name: "a", color: 0, amount: 1), .init(id: nil, name: "b", color: 0, amount: 1),
                   .init(id: nil, name: "c", color: 0, amount: 1)]
        XCTAssertEqual(FinanceMath.percents(odd).reduce(0, +), 100, "проценты в сумме ровно 100")
    }

    func testMonthlyNeededAndEta() {
        let now = T.at(12)
        let deadline = T.cal.date(byAdding: .month, value: 11, to: RitmCalendar.startOfMonth(now, T.cal))!
        XCTAssertEqual(FinanceMath.monthlyNeeded(target: 500_000_00, saved: 20_000_00, deadline: deadline, now: now, T.cal), 40_000_00,
                       "12 месяцев включая текущий")
        XCTAssertNil(FinanceMath.monthlyNeeded(target: 100, saved: 100, deadline: deadline, now: now, T.cal))
        XCTAssertNil(FinanceMath.monthlyNeeded(target: 100, saved: 0, deadline: nil, now: now, T.cal))
        let eta = FinanceMath.eta(target: 500_000_00, saved: 120_000_00, perMonth: 20_000_00, now: now, T.cal)!
        XCTAssertEqual(T.cal.dateComponents([.month], from: RitmCalendar.startOfMonth(now, T.cal), to: eta).month, 19)
    }

    func testByDay() {
        let a = Transaction(kind: .expense, amount: 1, date: T.at(10))
        let b = Transaction(kind: .expense, amount: 2, date: T.at(18))
        let c = Transaction(kind: .income, amount: 3, date: T.at(9, day: -1))
        let g = FinanceMath.byDay([a, c, b], T.cal)
        XCTAssertEqual(g.count, 2)
        XCTAssertEqual(g[0].items.map(\.amount), [2, 1], "свежие сверху")
        XCTAssertEqual(g[1].items.map(\.amount), [3])
    }
}

final class FinanceImportTests: XCTestCase {
    let cats = FinanceDefaults.categories.enumerated().map { FinCategory(name: $1.0, color: $1.1, isCustom: false, order: $0) }

    private func plan(_ json: String, tx: [Transaction] = [], goals: [SavingsGoal] = [], moves: [SavingsMove] = []) -> Result<FinanceImportPlan, ImportFailure> {
        FinanceImporter.plan(Data(json.utf8), categories: cats, transactions: tx, goals: goals, moves: moves, now: T.at(12), T.cal)
    }

    func testImportTransactionsWithNewCategory() throws {
        let p = try plan(#"""
        {"format":"ritm-finance","version":1,
         "categories":[{"name":"Кофе","color":"#FB923C"}],
         "transactions":[{"type":"expense","amount":350,"category":"кофе","date":"2026-12-10","note":"Капучино"},
                         {"type":"expense","amount":1240.5,"category":"Еда","date":"2026-12-10T19:40:00+03:00"},
                         {"type":"income","amount":165000,"date":"2026-12-11"},
                         {"type":"expense","amount":100}]}
        """#).get()
        XCTAssertEqual(p.newCats, 1)
        XCTAssertEqual(p.transactions.map(\.amount), [350_00, 1240_50, 165_000_00, 100_00])
        let coffee = p.categories.first { $0.name == "Кофе" }!
        XCTAssertEqual(coffee.color, 0xFB923C)
        XCTAssertEqual(p.transactions[0].categoryID, coffee.id, "категория по имени без учёта регистра")
        XCTAssertNil(p.transactions[2].categoryID)
        XCTAssertEqual(p.transactions[3].categoryID, cats.first { $0.name == "Другое" }!.id, "без категории — «Другое»")
        XCTAssertEqual(p.transactions[3].date, T.at(12), "без даты — сейчас")
    }

    func testErrors() {
        guard case .failure(let f) = plan(#"""
        {"format":"ritm-finance","version":1,"currency":"RUB",
         "transactions":[{"type":"expense","amount":0},{"type":"spend","amount":1},
                         {"type":"expense","amount":5,"category":"Нет такой"},{"type":"income","amount":5,"category":"Еда"},
                         {"type":"expense","amonut":5}],
         "savings":[{"title":"Цель","target":100,"moves":[{"amount":50,"date":"2026-12-01"},{"amount":-80,"date":"2026-12-02"}]}]}
        """#) else { return XCTFail("должно упасть") }
        let m = f.messages
        XCTAssertTrue(m.contains("Файл: неизвестное поле «currency»"))
        XCTAssertTrue(m.contains { $0.contains("Операция 5: неизвестное поле «amonut» — может, amount?") })
        XCTAssertTrue(m.contains { $0.contains("Операция 1: amount должен быть числом больше нуля") })
        XCTAssertTrue(m.contains { $0.contains("Операция 2: type должен быть expense или income") })
        XCTAssertTrue(m.contains { $0.contains("категории «Нет такой» нет") })
        XCTAssertTrue(m.contains { $0.contains("у поступлений нет категорий") })
        XCTAssertTrue(m.contains { $0.contains("взято больше, чем было отложено") })
    }

    func testMergeUpdatesByIDAndKeepsMoves() throws {
        let old = Transaction(kind: .expense, amount: 100, categoryID: cats[0].id, date: T.at(9), note: "старая")
        let goal = SavingsGoal(title: "Машина", target: 1000_00, color: 0xA78BFA)
        let move = SavingsMove(goalID: goal.id, amount: 300_00, date: T.at(9))
        let p = try plan(#"""
        {"format":"ritm-finance","version":1,
         "transactions":[{"id":"\#(old.id.uuidString)","type":"expense","amount":2,"category":"Еда"}],
         "savings":[{"id":"\#(goal.id.uuidString)","title":"Машина мечты","target":2000}]}
        """#, tx: [old], goals: [goal], moves: [move]).get()
        XCTAssertEqual(p.updatedTx, 1)
        XCTAssertEqual(p.newTx, 0)
        XCTAssertEqual(p.transactions[0].note, "старая", "note не указан — сохраняется")
        XCTAssertEqual(p.updatedGoals, 1)
        XCTAssertEqual(p.goals[0].title, "Машина мечты")
        XCTAssertEqual(p.moves, [move], "moves не указаны — прежние движения остаются")
    }

    func testExportRoundTrip() throws {
        let coffee = FinCategory(name: "Кофе", color: 0xFB923C, isCustom: true, order: 7)
        let all = cats + [coffee]
        let txs = [Transaction(kind: .expense, amount: 350_00, categoryID: coffee.id, date: T.at(10), note: "Капучино"),
                   Transaction(kind: .income, amount: 165_000_00, date: T.at(11))]
        let goal = SavingsGoal(title: "Машина", target: 500_000_00, deadline: RitmCalendar.startOfMonth(T.at(12, day: 400), T.cal), color: 0xA78BFA)
        let moves = [SavingsMove(goalID: goal.id, amount: 20_000_00, date: T.at(12))]
        let data = try FinanceExporter.export(categories: all, transactions: txs, goals: [goal], moves: moves, timeZone: RitmCalendar.moscow)
        XCTAssertEqual(FinanceImporter.unknownFieldErrors(data), [])
        let p = try FinanceImporter.plan(data, categories: cats, transactions: [], goals: [], moves: [], now: T.at(13), T.cal).get()
        XCTAssertEqual(p.transactions.map(\.amount), txs.map(\.amount))
        XCTAssertEqual(p.transactions.map(\.id), txs.map(\.id))
        XCTAssertEqual(p.goals.first?.deadline, goal.deadline)
        XCTAssertEqual(p.moves.map(\.amount), [20_000_00])
        XCTAssertEqual(p.categories.first { $0.name == "Кофе" }?.id, coffee.id)
    }
}

final class FinanceStoreTests: XCTestCase {
    @MainActor
    func testSeedAddDeleteCategoryAndMoves() throws {
        let container = try Persistence.makeContainer(inMemory: true)
        let fin = FinanceStore(context: container.mainContext)
        XCTAssertEqual(fin.categories().map(\.name), FinanceDefaults.categories.map { $0.0 }, "стартовые категории")
        let coffee = try fin.addCategory(name: "Кофе", color: 0xFB923C)
        XCTAssertThrowsError(try fin.addCategory(name: "кофе", color: 0)) { XCTAssertEqual($0 as? FinanceError, .categoryNameTaken) }
        let t = try fin.add(Transaction(kind: .expense, amount: 350_00, categoryID: coffee.id))
        try fin.add(Transaction(kind: .income, amount: 1000_00, categoryID: coffee.id))
        XCTAssertNil(fin.transactions().first { $0.kind == .income }?.categoryID, "у поступления категория сбрасывается")
        try fin.deleteCategory(coffee.id)
        XCTAssertEqual(fin.transactions().first { $0.id == t.id }?.categoryID, fin.otherCategory?.id, "траты удалённой — в «Другое»")
        XCTAssertThrowsError(try fin.deleteCategory(fin.otherCategory!.id)) { XCTAssertEqual($0 as? FinanceError, .builtInCategory) }

        let g = try fin.addGoal(SavingsGoal(title: "Машина", target: 500_00, color: 0xA78BFA), initial: 100_00)
        try fin.move(goal: g.id, amount: 50_00)
        XCTAssertThrowsError(try fin.move(goal: g.id, amount: -500_00))
        try fin.move(goal: g.id, amount: -30_00)
        XCTAssertEqual(FinanceMath.saved(g.id, fin.moves()), 120_00)
        XCTAssertEqual(FinanceMath.free(fin.transactions(), fin.moves()), 1000_00 - 350_00 - 120_00)
        fin.deleteGoal(g.id)
        XCTAssertEqual(fin.moves().count, 0, "удалили цель — отложенное вернулось в «Свободно»")
        XCTAssertThrowsError(try fin.add(Transaction(kind: .expense, amount: 0)))
    }

    @MainActor
    func testV3StoreOpensInV4() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let url = dir.appendingPathComponent("ritm.store")
        let task = TaskSnapshot(title: "Задача V3", status: .backlog, result: "итог", checklist: [CheckItem(text: "п")])
        let goal = GoalSnapshot(title: "Цель V3", stages: [StageSnapshot(title: "1")], color: .teal)
        do {
            let schema = Schema(versionedSchema: SchemaV3.self)
            let container = try ModelContainer(for: schema, configurations: [ModelConfiguration(schema: schema, url: url)])
            let ctx = ModelContext(container)
            ctx.insert(SchemaV3.TaskItem(task))
            ctx.insert(SchemaV3.GoalItem(goal))
            try ctx.save()
        }
        let container = try Persistence.makeContainer(inMemory: false, url: url)
        let t = try container.mainContext.fetch(FetchDescriptor<TaskItem>()).first?.snapshot
        XCTAssertEqual(t?.title, "Задача V3")
        XCTAssertEqual(t?.result, "итог")
        XCTAssertEqual(t?.checklist.map(\.text), ["п"])
        XCTAssertEqual(try container.mainContext.fetch(FetchDescriptor<GoalItem>()).first?.snapshot.color, .teal)
        let fin = FinanceStore(context: container.mainContext)
        XCTAssertEqual(fin.categories().count, FinanceDefaults.categories.count, "после миграции категории создаются")
        XCTAssertEqual(fin.transactions().count, 0)
    }
}
