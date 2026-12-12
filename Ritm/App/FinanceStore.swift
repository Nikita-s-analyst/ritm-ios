import Foundation
import SwiftData

/// Все изменения финансов идут через это хранилище: проверка, сохранение, обновление экранов.
@MainActor
final class FinanceStore: ObservableObject {
    let context: ModelContext
    var now: () -> Date = { .now }
    @Published private(set) var revision = 0

    init(context: ModelContext) {
        self.context = context
        seedCategoriesIfNeeded()
    }

    // MARK: чтение

    func categories() -> [FinCategory] {
        ((try? context.fetch(FetchDescriptor<FinCategoryItem>())) ?? []).map(\.snapshot)
            .sorted { $0.order != $1.order ? $0.order < $1.order : $0.name < $1.name }
    }

    func transactions() -> [Transaction] {
        ((try? context.fetch(FetchDescriptor<TransactionItem>())) ?? []).map(\.snapshot)
    }

    func goals() -> [SavingsGoal] {
        ((try? context.fetch(FetchDescriptor<SavingsGoalItem>())) ?? []).map(\.snapshot).sorted { $0.createdAt < $1.createdAt }
    }

    func moves() -> [SavingsMove] {
        ((try? context.fetch(FetchDescriptor<SavingsMoveItem>())) ?? []).map(\.snapshot)
    }

    var otherCategory: FinCategory? { categories().first { !$0.isCustom && $0.name == FinanceDefaults.otherName } }

    private func txItem(_ id: UUID) -> TransactionItem? {
        var d = FetchDescriptor<TransactionItem>(predicate: #Predicate { $0.id == id })
        d.fetchLimit = 1
        return try? context.fetch(d).first
    }

    private func catItem(_ id: UUID) -> FinCategoryItem? {
        var d = FetchDescriptor<FinCategoryItem>(predicate: #Predicate { $0.id == id })
        d.fetchLimit = 1
        return try? context.fetch(d).first
    }

    private func goalItem(_ id: UUID) -> SavingsGoalItem? {
        var d = FetchDescriptor<SavingsGoalItem>(predicate: #Predicate { $0.id == id })
        d.fetchLimit = 1
        return try? context.fetch(d).first
    }

    // MARK: операции

    @discardableResult
    func add(_ t: Transaction, isDemo: Bool = false) throws -> Transaction {
        guard t.amount > 0 else { throw FinanceError.amountNotPositive }
        var t = t
        t.note = t.note.trimmingCharacters(in: .whitespacesAndNewlines)
        if t.kind == .income { t.categoryID = nil }
        else if t.categoryID == nil { t.categoryID = otherCategory?.id }
        context.insert(TransactionItem(t, isDemo: isDemo))
        commit()
        return t
    }

    func update(_ t: Transaction) throws {
        guard t.amount > 0 else { throw FinanceError.amountNotPositive }
        guard let item = txItem(t.id) else { return }
        var t = t
        t.note = t.note.trimmingCharacters(in: .whitespacesAndNewlines)
        if t.kind == .income { t.categoryID = nil }
        else if t.categoryID == nil { t.categoryID = otherCategory?.id }
        item.apply(t)
        commit()
    }

    func deleteTransaction(_ id: UUID) {
        guard let item = txItem(id) else { return }
        context.delete(item)
        commit()
    }

    // MARK: категории

    @discardableResult
    func addCategory(name: String, color: UInt32) throws -> FinCategory {
        let n = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !n.isEmpty else { throw FinanceError.emptyTitle }
        let all = categories()
        guard !all.contains(where: { $0.name.lowercased() == n.lowercased() }) else { throw FinanceError.categoryNameTaken }
        let c = FinCategory(name: n, color: color, isCustom: true, order: (all.map(\.order).max() ?? 0) + 1)
        context.insert(FinCategoryItem(c))
        commit()
        return c
    }

    func updateCategory(_ c: FinCategory) throws {
        let n = c.name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !n.isEmpty else { throw FinanceError.emptyTitle }
        guard !categories().contains(where: { $0.id != c.id && $0.name.lowercased() == n.lowercased() }) else {
            throw FinanceError.categoryNameTaken
        }
        guard let item = catItem(c.id) else { return }
        var c = c
        c.name = n
        item.apply(c)
        commit()
    }

    /// Удалить свою категорию: её траты уходят в «Другое»
    func deleteCategory(_ id: UUID) throws {
        guard let item = catItem(id) else { return }
        guard item.isCustom else { throw FinanceError.builtInCategory }
        let other = otherCategory?.id
        for t in (try? context.fetch(FetchDescriptor<TransactionItem>())) ?? [] where t.categoryID == id {
            t.categoryID = other
        }
        context.delete(item)
        commit()
    }

    func spentCount(category id: UUID) -> Int { transactions().filter { $0.categoryID == id }.count }

    // MARK: цели накоплений

    @discardableResult
    func addGoal(_ g: SavingsGoal, initial: Kopecks = 0, isDemo: Bool = false) throws -> SavingsGoal {
        var g = g
        g.title = g.title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !g.title.isEmpty else { throw FinanceError.emptyTitle }
        guard g.target > 0 else { throw FinanceError.amountNotPositive }
        context.insert(SavingsGoalItem(g, isDemo: isDemo))
        if initial > 0 { context.insert(SavingsMoveItem(SavingsMove(goalID: g.id, amount: initial, date: now()), isDemo: isDemo)) }
        commit()
        return g
    }

    func updateGoal(_ g: SavingsGoal) throws {
        var g = g
        g.title = g.title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !g.title.isEmpty else { throw FinanceError.emptyTitle }
        guard g.target > 0 else { throw FinanceError.amountNotPositive }
        guard let item = goalItem(g.id) else { return }
        item.apply(g)
        commit()
    }

    /// Удалить цель: отложенное возвращается в «Свободно» (движения удаляются)
    func deleteGoal(_ id: UUID) {
        guard let item = goalItem(id) else { return }
        for m in (try? context.fetch(FetchDescriptor<SavingsMoveItem>())) ?? [] where m.goalID == id { context.delete(m) }
        context.delete(item)
        commit()
    }

    /// Отложить (amount > 0) или взять (amount < 0)
    func move(goal id: UUID, amount: Kopecks, isDemo: Bool = false) throws {
        guard amount != 0 else { throw FinanceError.amountNotPositive }
        if amount < 0 {
            let saved = FinanceMath.saved(id, moves())
            guard -amount <= saved else { throw FinanceError.takeMoreThanSaved(saved) }
        }
        context.insert(SavingsMoveItem(SavingsMove(goalID: id, amount: amount, date: now()), isDemo: isDemo))
        commit()
    }

    // MARK: импорт

    func apply(_ plan: FinanceImportPlan) {
        if plan.mode == .replace {
            for t in (try? context.fetch(FetchDescriptor<TransactionItem>())) ?? [] { context.delete(t) }
            for g in (try? context.fetch(FetchDescriptor<SavingsGoalItem>())) ?? [] { context.delete(g) }
            for m in (try? context.fetch(FetchDescriptor<SavingsMoveItem>())) ?? [] { context.delete(m) }
            for c in (try? context.fetch(FetchDescriptor<FinCategoryItem>())) ?? [] where c.isCustom { context.delete(c) }
            try? context.save()
        }
        for c in plan.categories {
            if let item = catItem(c.id) { item.apply(c) } else { context.insert(FinCategoryItem(c)) }
        }
        for t in plan.transactions {
            if let item = txItem(t.id) { item.apply(t) } else { context.insert(TransactionItem(t)) }
        }
        let goalIDs = Set(plan.goals.map(\.id))
        for g in plan.goals {
            if let item = goalItem(g.id) { item.apply(g) } else { context.insert(SavingsGoalItem(g)) }
        }
        // движения целей из файла заменяют их прежние движения целиком
        for m in (try? context.fetch(FetchDescriptor<SavingsMoveItem>())) ?? [] where goalIDs.contains(m.goalID) { context.delete(m) }
        for m in plan.moves { context.insert(SavingsMoveItem(m)) }
        commit()
    }

    // MARK: демо

    var hasDemo: Bool {
        ((try? context.fetch(FetchDescriptor<TransactionItem>(predicate: #Predicate { $0.isDemo }))) ?? []).isEmpty == false
    }

    // MARK: служебное

    private func seedCategoriesIfNeeded() {
        guard ((try? context.fetchCount(FetchDescriptor<FinCategoryItem>())) ?? 0) == 0 else { return }
        for (i, (name, color)) in FinanceDefaults.categories.enumerated() {
            context.insert(FinCategoryItem(FinCategory(name: name, color: color, isCustom: false, order: i)))
        }
        try? context.save()
    }

    func refresh() { revision += 1 }

    private func commit() {
        do { try context.save() } catch { print("finance save failed:", error) }
        revision += 1
    }
}
