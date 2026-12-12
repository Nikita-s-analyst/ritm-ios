import SwiftUI
import Charts
import UniformTypeIdentifiers

/// Куда можно уйти с обзора финансов
enum FinanceRoute: Hashable {
    case operations
    case savings
}

/// Что открыть в окне записи
enum TxSheet: Identifiable {
    case new(TxKind)
    case edit(Transaction)
    var id: String {
        switch self {
        case .new(let k): return "new-" + k.rawValue
        case .edit(let t): return "edit-" + t.id.uuidString
        }
    }
}

// MARK: - I1 · Обзор

struct FinanceView: View {
    @EnvironmentObject private var fin: FinanceStore
    @State private var path: NavigationPath = {
        var p = NavigationPath()
        switch LaunchArgs.screen {
        case "finops": p.append(FinanceRoute.operations)
        case "finsave": p.append(FinanceRoute.savings)
        default: break
        }
        return p
    }()
    @State private var monthStart = RitmCalendar.startOfMonth(.now)
    @State private var sheet: TxSheet? = LaunchArgs.screen == "finadd" ? .new(.expense) : nil
    @State private var importing = false
    @State private var exporting = false
    @State private var exportDoc = JSONDocument(data: Data())
    @State private var pendingReplace: FinanceImportPlan?
    @State private var message: String?

    var body: some View {
        NavigationStack(path: $path) {
            ScrollView {
                overview
                    .padding(.horizontal, 16)
                    .padding(.bottom, 24)
            }
            .navigationTitle("Финансы")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) { menu }
            }
            .navigationDestination(for: FinanceRoute.self) { route in
                switch route {
                case .operations: OperationsView(initialMonth: monthStart)
                case .savings: SavingsView()
                }
            }
        }
        .sheet(item: $sheet) { s in AddTransactionSheet(mode: s) }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.json]) { result in
            switch result {
            case .failure(let e): message = e.localizedDescription
            case .success(let url):
                let access = url.startAccessingSecurityScopedResource()
                defer { if access { url.stopAccessingSecurityScopedResource() } }
                guard let data = try? Data(contentsOf: url) else { message = "Не удалось прочитать файл"; return }
                importData(data)
            }
        }
        .fileExporter(isPresented: $exporting, document: exportDoc, contentType: .json,
                      defaultFilename: "Ритм финансы " + Date.now.formatted(.iso8601.year().month().day())) { result in
            if case .failure(let e) = result { message = "Экспорт не удался: \(e.localizedDescription)" }
        }
        .confirmationDialog("Заменить все финансы?", isPresented: Binding(get: { pendingReplace != nil }, set: { if !$0 { pendingReplace = nil } }),
                            titleVisibility: .visible, presenting: pendingReplace) { plan in
            Button("Заменить", role: .destructive) {
                fin.apply(plan)
                message = "Финансы заменены: операций \(plan.transactions.count), целей \(plan.goals.count)"
            }
        } message: { _ in
            Text("Режим replace: все операции, цели и свои категории удалятся. Сначала сделай экспорт, если нужен бэкап.")
        }
        .alert("Финансы", isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) {
            Button("Ок", role: .cancel) {}
        } message: { Text(message ?? "") }
    }

    // MARK: меню «⋯»

    private var menu: some View {
        Menu {
            Section {
                Button { sheet = .new(.expense) } label: { Label("Трата", systemImage: "minus.circle") }
                    .accessibilityIdentifier("menuExpense")
                Button { sheet = .new(.income) } label: { Label("Поступление", systemImage: "plus.circle") }
                    .accessibilityIdentifier("menuIncome")
            }
            Section("JSON") {
                Button { importing = true } label: { Label("Импорт из файла", systemImage: "square.and.arrow.down") }
                Button { pasteJSON() } label: { Label("Вставить из буфера", systemImage: "doc.on.clipboard") }
                Button { startExport() } label: { Label("Экспорт в файл", systemImage: "square.and.arrow.up") }
                Button { copyJSON() } label: { Label("Скопировать JSON", systemImage: "doc.on.doc") }
                Button {
                    UIPasteboard.general.string = FinanceInstruction.text(categories: fin.categories())
                    message = "Инструкция скопирована. Вставь её в чат с Claude и допиши траты."
                } label: { Label("Инструкция для Claude", systemImage: "text.bubble") }
            }
        } label: {
            Image(systemName: "ellipsis")
        }
        .accessibilityIdentifier("financeMenu")
        .accessibilityLabel("Добавить или импорт")
    }

    // MARK: обзор

    @ViewBuilder private var overview: some View {
        let _ = fin.revision
        let txs = fin.transactions()
        let moves = fin.moves()
        let cats = fin.categories()
        let goals = fin.goals()
        let month = FinanceMath.month(monthStart, txs, moves)
        let free = FinanceMath.free(txs, moves)
        let balance = FinanceMath.balance(txs)

        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                Button { shiftMonth(-1) } label: { Image(systemName: "chevron.left") }
                    .accessibilityLabel("Предыдущий месяц")
                Text(PlanMath.monthTitle(monthStart)).font(.subheadline.weight(.semibold))
                    .accessibilityIdentifier("finMonth")
                Button { shiftMonth(1) } label: { Image(systemName: "chevron.right") }
                    .accessibilityLabel("Следующий месяц")
            }
            .foregroundStyle(Theme.secondaryText)
            .buttonStyle(.plain)

            // Свободно — за всё время; пришло/ушло — за выбранный месяц
            VStack(alignment: .leading, spacing: 4) {
                Text("СВОБОДНО").font(.caption.weight(.bold)).tracking(0.6).foregroundStyle(Theme.secondaryText)
                Text(Money.text(free)).font(.system(size: 36, weight: .bold)).monospacedDigit()
                    .foregroundStyle(free < 0 ? Theme.alarm : .primary)
                    .accessibilityIdentifier("finFree")
                Text("остаток \(Money.text(balance)) · в накоплениях \(Money.text(FinanceMath.savedTotal(moves)))")
                    .font(.caption).foregroundStyle(Theme.secondaryText)
                HStack(spacing: 8) {
                    totalBox("Пришло", Money.text(month.income, sign: true), Theme.done, Theme.done.opacity(0.12))
                    totalBox("Ушло", month.expense > 0 ? "−" + Money.text(month.expense) : Money.text(0), .primary, Color.white.opacity(0.05))
                }
                .padding(.top, 8)
            }
            .card()

            donutCard(FinanceMath.byCategory(monthStart, txs, cats), total: month.expense)

            NavigationLink(value: FinanceRoute.savings) {
                savingsCard(goals, moves)
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("savingsLink")

            NavigationLink(value: FinanceRoute.operations) {
                recentCard(txs, cats)
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("operationsLink")
        }
    }

    private func totalBox(_ title: String, _ value: String, _ color: Color, _ bg: Color) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.caption).foregroundStyle(Theme.secondaryText)
            Text(value).font(.headline).monospacedDigit().foregroundStyle(color).lineLimit(1).minimumScaleFactor(0.7)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 12).padding(.vertical, 8)
        .background(bg, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    @ViewBuilder private func donutCard(_ slices: [FinanceMath.Slice], total: Kopecks) -> some View {
        let pct = FinanceMath.percents(slices)
        HStack(spacing: 16) {
            ZStack {
                if slices.isEmpty {
                    Circle().stroke(Color.white.opacity(0.08), lineWidth: 18)
                } else {
                    Chart(slices, id: \.name) { s in
                        SectorMark(angle: .value("Сумма", Double(s.amount)), innerRadius: .ratio(0.7), angularInset: 1.5)
                            .cornerRadius(3)
                            .foregroundStyle(Color(hex: s.color))
                    }
                    .chartLegend(.hidden)
                }
                VStack(spacing: 0) {
                    Text(shortMoney(total)).font(.headline).monospacedDigit()
                    Text("траты").font(.caption2).foregroundStyle(Theme.secondaryText)
                }
            }
            .frame(width: 116, height: 116)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Траты за месяц: \(Money.text(total))")
            .accessibilityIdentifier("donut")

            VStack(alignment: .leading, spacing: 4) {
                if slices.isEmpty {
                    Text("В этом месяце трат нет").font(.subheadline).foregroundStyle(Theme.secondaryText)
                }
                ForEach(Array(slices.enumerated()), id: \.offset) { i, s in
                    HStack(spacing: 8) {
                        Circle().fill(Color(hex: s.color)).frame(width: 8, height: 8)
                        Text(s.name).font(.caption).lineLimit(1)
                        Spacer(minLength: 4)
                        Text("\(pct[i])%").font(.caption).monospacedDigit().foregroundStyle(Theme.secondaryText)
                    }
                    .accessibilityElement(children: .combine)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .card()
    }

    private func savingsCard(_ goals: [SavingsGoal], _ moves: [SavingsMove]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Накопления").font(.headline)
                Spacer()
                Text(Money.text(FinanceMath.savedTotal(moves)) + " ›").font(.subheadline).foregroundStyle(Theme.secondaryText)
            }
            if goals.isEmpty {
                Text("Целей пока нет — заведи первую").font(.caption).foregroundStyle(Theme.secondaryText)
            } else {
                HStack(spacing: 4) {
                    ForEach(goals) { g in
                        Capsule().fill(Color(hex: g.color)).frame(height: 6)
                    }
                }
                Text(goals.map { g in
                    "\(g.title) \(Int((Double(FinanceMath.saved(g.id, moves)) * 100 / Double(max(g.target, 1))).rounded()))%"
                }.joined(separator: " · "))
                .font(.caption).foregroundStyle(Theme.secondaryText).lineLimit(2)
            }
        }
        .card()
        .contentShape(Rectangle())
    }

    private func recentCard(_ txs: [Transaction], _ cats: [FinCategory]) -> some View {
        let recent = txs.sorted { $0.date != $1.date ? $0.date > $1.date : $0.createdAt > $1.createdAt }.prefix(2)
        return VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text("Операции").font(.headline)
                Spacer()
                Text("все ›").font(.subheadline).foregroundStyle(Theme.secondaryText)
            }
            if recent.isEmpty {
                Text("Пока пусто. Нажми «⋯» → «Трата».").font(.caption).foregroundStyle(Theme.secondaryText).padding(.vertical, 6)
            }
            ForEach(Array(recent)) { t in
                TxRow(tx: t, category: t.categoryID.flatMap { id in cats.first { $0.id == id } })
            }
        }
        .card()
        .contentShape(Rectangle())
    }

    private func shortMoney(_ k: Kopecks) -> String {
        let r = k / 100
        if r >= 10_000 { return "\(r / 1000) тыс" }
        return Money.text(k)
    }

    private func shiftMonth(_ n: Int) {
        monthStart = RitmCalendar.calendar.date(byAdding: .month, value: n, to: monthStart)!
    }

    // MARK: JSON

    private func importData(_ data: Data) {
        switch FinanceImporter.plan(data, categories: fin.categories(), transactions: fin.transactions(),
                                    goals: fin.goals(), moves: fin.moves()) {
        case .failure(let f):
            message = "Ничего не импортировано:\n" + f.messages.prefix(15).joined(separator: "\n")
                + (f.messages.count > 15 ? "\n…и ещё \(f.messages.count - 15)" : "")
        case .success(let plan):
            if plan.mode == .replace {
                pendingReplace = plan
            } else {
                fin.apply(plan)
                var lines = ["Операций добавлено: \(plan.newTx), обновлено: \(plan.updatedTx)"]
                if !plan.goals.isEmpty { lines.append("Целей добавлено: \(plan.newGoals), обновлено: \(plan.updatedGoals)") }
                if plan.newCats > 0 { lines.append("Новых категорий: \(plan.newCats)") }
                message = lines.joined(separator: "\n")
            }
        }
    }

    private func pasteJSON() {
        guard let text = UIPasteboard.general.string, let data = TaskImporter.extractJSON(text) else {
            message = "В буфере нет JSON — скопируй ответ Claude целиком"
            return
        }
        importData(data)
    }

    private func exportData() throws -> Data {
        try FinanceExporter.export(categories: fin.categories(), transactions: fin.transactions(), goals: fin.goals(), moves: fin.moves())
    }

    private func startExport() {
        do {
            exportDoc = JSONDocument(data: try exportData())
            exporting = true
        } catch { message = "Экспорт не удался: \(error.localizedDescription)" }
    }

    private func copyJSON() {
        do {
            UIPasteboard.general.string = String(decoding: try exportData(), as: UTF8.self)
            message = "JSON финансов скопирован"
        } catch { message = "Экспорт не удался: \(error.localizedDescription)" }
    }
}

// MARK: - строка операции

struct TxRow: View {
    let tx: Transaction
    let category: FinCategory?
    var showTime = false

    var body: some View {
        let color: Color = tx.kind == .income ? Theme.done : Color(hex: category?.color ?? FinanceDefaults.otherColor)
        HStack(spacing: 12) {
            Circle().fill(color.opacity(0.18)).frame(width: 34, height: 34)
                .overlay(Circle().fill(color).frame(width: 10, height: 10))
            VStack(alignment: .leading, spacing: 2) {
                Text(tx.note.isEmpty ? (tx.kind == .income ? "Поступление" : (category?.name ?? FinanceDefaults.otherName)) : tx.note)
                    .font(.body.weight(.semibold)).lineLimit(1)
                Text(subtitle).font(.caption).foregroundStyle(Theme.secondaryText).lineLimit(1)
            }
            Spacer(minLength: 6)
            Text(tx.kind == .income ? Money.text(tx.amount, sign: true) : "−" + Money.text(tx.amount))
                .font(.body.weight(.bold)).monospacedDigit()
                .foregroundStyle(tx.kind == .income ? Theme.done : .primary)
        }
        .padding(.vertical, 6)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("txRow")
    }

    private var subtitle: String {
        let kind = tx.kind == .income ? "Поступление" : (category?.name ?? FinanceDefaults.otherName)
        let when = showTime ? RitmCalendar.hm(tx.date) : RitmCalendar.relative(tx.date)
        return kind + " · " + when
    }
}

// MARK: - I3 / I7 · Запись и правка операции

struct AddTransactionSheet: View {
    @EnvironmentObject private var fin: FinanceStore
    @Environment(\.dismiss) private var dismiss
    let mode: TxSheet

    @State private var kind: TxKind
    @State private var amount: String
    @State private var date: Date
    @State private var note: String
    @State private var categoryID: UUID?
    @State private var noteOpen: Bool
    @State private var error: String?
    @State private var confirmDelete = false
    @State private var categorySheet: CategorySheetMode?

    init(mode: TxSheet) {
        self.mode = mode
        switch mode {
        case .new(let k):
            _kind = State(initialValue: k)
            _amount = State(initialValue: "")
            _date = State(initialValue: .now)
            _note = State(initialValue: "")
            _categoryID = State(initialValue: nil)
            _noteOpen = State(initialValue: false)
        case .edit(let t):
            _kind = State(initialValue: t.kind)
            let a = Money.text(t.amount).replacingOccurrences(of: "\u{00A0}₽", with: "").replacingOccurrences(of: "\u{202F}", with: "")
            _amount = State(initialValue: a)
            _date = State(initialValue: t.date)
            _note = State(initialValue: t.note)
            _categoryID = State(initialValue: t.categoryID)
            _noteOpen = State(initialValue: !t.note.isEmpty)
        }
    }

    private var editing: Transaction? {
        if case .edit(let t) = mode { return t }
        return nil
    }

    /// Новая трата сохраняется тапом по категории; поступление и правка — кнопкой «Сохранить»
    private var needsSaveButton: Bool { editing != nil || kind == .income }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 14) {
                    Picker("Тип", selection: $kind) {
                        Text("Трата").tag(TxKind.expense)
                        Text("Поступление").tag(TxKind.income)
                    }
                    .pickerStyle(.segmented)
                    .frame(maxWidth: 260)
                    .accessibilityIdentifier("txKind")

                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text(Keypad.display(amount)).font(.system(size: 50, weight: .bold)).monospacedDigit()
                            .foregroundStyle(amount.isEmpty ? Theme.secondaryText : .primary)
                            .lineLimit(1).minimumScaleFactor(0.5)
                            .accessibilityIdentifier("txAmount")
                        Text("₽").font(.system(size: 34, weight: .medium)).foregroundStyle(Theme.secondaryText)
                    }

                    HStack(spacing: 8) {
                        DatePicker("Когда", selection: $date, displayedComponents: [.date, .hourAndMinute])
                            .labelsHidden()
                        if noteOpen {
                            TextField("Заметка", text: $note)
                                .textFieldStyle(.roundedBorder)
                                .accessibilityIdentifier("txNote")
                        } else {
                            Button("+ заметка") { noteOpen = true }
                                .font(.subheadline)
                                .foregroundStyle(Theme.secondaryText)
                                .accessibilityIdentifier("addNote")
                        }
                    }

                    if kind == .expense {
                        VStack(alignment: .leading, spacing: 8) {
                            Text(editing == nil ? "КАТЕГОРИЯ · ТАП — СРАЗУ СОХРАНИТЬ" : "КАТЕГОРИЯ")
                                .font(.caption.weight(.bold)).tracking(0.6).foregroundStyle(Theme.secondaryText)
                            categoryGrid
                        }
                    }

                    if let error {
                        Text(error).font(.subheadline).foregroundStyle(Theme.alarm).accessibilityIdentifier("txError")
                    }

                    KeypadView(onKey: { amount = Keypad.press($0, to: amount); error = nil }, extra: ",")

                    if editing != nil {
                        Button(role: .destructive) { confirmDelete = true } label: {
                            Text("Удалить операцию").font(.body.weight(.semibold)).frame(maxWidth: .infinity)
                        }
                        .secondaryGlass()
                        .tint(Theme.alarm)
                        .controlSize(.large)
                        .accessibilityIdentifier("deleteTx")
                    }
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 24)
            }
            .navigationTitle(editing == nil ? "Новая запись" : "Операция")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Отмена") { dismiss() } }
                if needsSaveButton {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Сохранить") { save(category: categoryID) }.accessibilityIdentifier("saveTx")
                    }
                }
            }
            .confirmationDialog("Удалить операцию?", isPresented: $confirmDelete, titleVisibility: .visible) {
                Button("Удалить", role: .destructive) {
                    if let id = editing?.id { fin.deleteTransaction(id) }
                    dismiss()
                }
                .accessibilityIdentifier("confirmDeleteTx")
            } message: {
                Text("Остаток и диаграмма пересчитаются.")
            }
            .sheet(item: $categorySheet) { m in
                CategorySheet(mode: m) { created in
                    // своя категория создана из записи траты — сразу сохраняем трату в неё
                    // (с паузой: сначала закрывается окно категории, потом это)
                    if editing == nil {
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { save(category: created.id) }
                    } else {
                        categoryID = created.id
                    }
                }
            }
        }
        .presentationDetents([.large])
    }

    private var categoryGrid: some View {
        let cats = fin.categories()
        return LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 4), spacing: 6) {
            ForEach(cats) { c in
                let on = editing != nil && categoryID == c.id
                Button { tapCategory(c) } label: {
                    VStack(spacing: 4) {
                        Circle().fill(Color(hex: c.color)).frame(width: 10, height: 10)
                        Text(c.name).font(.caption.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.7)
                    }
                    .frame(maxWidth: .infinity, minHeight: 56)
                    .background(Color(hex: c.color).opacity(on ? 0.3 : 0.12), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                    .overlay {
                        if on { RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(Color(hex: c.color), lineWidth: 2) }
                    }
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("cat-\(c.name)")
                .contextMenu {
                    if c.isCustom {
                        Button("Изменить") { categorySheet = .edit(c) }
                    }
                }
            }
            Button { categorySheet = .new } label: {
                Text("+ своя").font(.caption.weight(.semibold)).foregroundStyle(Theme.secondaryText)
                    .frame(maxWidth: .infinity, minHeight: 56)
                    .overlay {
                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                            .strokeBorder(Color.white.opacity(0.2), style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
                    }
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("addCategory")
        }
    }

    private func tapCategory(_ c: FinCategory) {
        if editing != nil {
            categoryID = c.id
        } else {
            save(category: c.id)
        }
    }

    private func save(category: UUID?) {
        guard let k = Money.parse(amount), k > 0 else { error = "Сначала введи сумму"; return }
        var t = editing ?? Transaction(kind: kind, amount: k)
        t.kind = kind
        t.amount = k
        t.date = date
        t.note = note
        t.categoryID = kind == .expense ? category : nil
        do {
            if editing == nil { try fin.add(t) } else { try fin.update(t) }
            dismiss()
        } catch {
            self.error = error.localizedDescription
        }
    }
}

/// Своя клавиатура для сумм: цифры, запятая или «000», стирание
struct KeypadView: View {
    let onKey: (String) -> Void
    var extra: String = ","

    var body: some View {
        let keys = ["1", "2", "3", "4", "5", "6", "7", "8", "9", extra, "0", "⌫"]
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 3), spacing: 6) {
            ForEach(keys, id: \.self) { k in
                Button { onKey(k) } label: {
                    Group {
                        if k == "⌫" { Image(systemName: "delete.left") } else { Text(k) }
                    }
                    .font(.title2.weight(.medium))
                    .frame(maxWidth: .infinity, minHeight: 50)
                    .background(Color.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("key-\(k)")
                .accessibilityLabel(k == "⌫" ? "Стереть" : k)
            }
        }
    }
}

// MARK: - I10 · Своя категория

enum CategorySheetMode: Identifiable {
    case new
    case edit(FinCategory)
    var id: String {
        switch self {
        case .new: return "new"
        case .edit(let c): return c.id.uuidString
        }
    }
}

struct CategorySheet: View {
    @EnvironmentObject private var fin: FinanceStore
    @Environment(\.dismiss) private var dismiss
    let mode: CategorySheetMode
    var onCreated: (FinCategory) -> Void = { _ in }

    @State private var name: String
    @State private var color: UInt32
    @State private var error: String?
    @State private var confirmDelete = false

    init(mode: CategorySheetMode, onCreated: @escaping (FinCategory) -> Void = { _ in }) {
        self.mode = mode
        self.onCreated = onCreated
        switch mode {
        case .new:
            _name = State(initialValue: "")
            _color = State(initialValue: FinanceDefaults.palette[6])
        case .edit(let c):
            _name = State(initialValue: c.name)
            _color = State(initialValue: c.color)
        }
    }

    private var existing: FinCategory? {
        if case .edit(let c) = mode { return c }
        return nil
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    TextField("Название, например «Кофе»", text: $name)
                        .font(.title3.weight(.bold))
                        .padding(14)
                        .background(Theme.card, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                        .accessibilityIdentifier("categoryName")

                    Text("ЦВЕТ").font(.caption.weight(.bold)).tracking(0.6).foregroundStyle(Theme.secondaryText)
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: 6), spacing: 12) {
                        ForEach(FinanceDefaults.palette, id: \.self) { c in
                            Button { color = c } label: {
                                Circle().fill(Color(hex: c)).frame(width: 34, height: 34)
                                    .overlay { if c == color { Circle().strokeBorder(.white, lineWidth: 3).padding(-5) } }
                                    .frame(maxWidth: .infinity, minHeight: 44)
                            }
                            .buttonStyle(.plain)
                        }
                    }

                    Text("КАК БУДЕТ ВЫГЛЯДЕТЬ").font(.caption.weight(.bold)).tracking(0.6).foregroundStyle(Theme.secondaryText)
                    HStack(spacing: 12) {
                        VStack(spacing: 4) {
                            Circle().fill(Color(hex: color)).frame(width: 10, height: 10)
                            Text(name.isEmpty ? "Название" : name).font(.caption.weight(.semibold)).lineLimit(1)
                        }
                        .frame(width: 86, height: 58)
                        .background(Color(hex: color).opacity(0.12), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                        Text(existing == nil ? "После «Создать» трата сразу сохранится в эту категорию."
                                             : "Долгое нажатие на категорию в сетке открывает это окно.")
                            .font(.caption).foregroundStyle(Theme.secondaryText)
                    }

                    if let error {
                        Text(error).font(.subheadline).foregroundStyle(Theme.alarm)
                    }

                    if existing != nil {
                        Button(role: .destructive) { confirmDelete = true } label: {
                            Text("Удалить категорию").font(.body.weight(.semibold)).frame(maxWidth: .infinity)
                        }
                        .secondaryGlass()
                        .tint(Theme.alarm)
                        .controlSize(.large)
                    }
                }
                .padding(16)
            }
            .navigationTitle(existing == nil ? "Новая категория" : "Категория")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Отмена") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(existing == nil ? "Создать" : "Сохранить", action: save).accessibilityIdentifier("saveCategory")
                }
            }
            .confirmationDialog("Удалить категорию?", isPresented: $confirmDelete, titleVisibility: .visible) {
                Button("Удалить", role: .destructive) {
                    if let id = existing?.id {
                        do { try fin.deleteCategory(id); dismiss() } catch { self.error = error.localizedDescription }
                    }
                }
            } message: {
                let n = existing.map { fin.spentCount(category: $0.id) } ?? 0
                Text(n > 0 ? "Её траты (\(n)) перейдут в «Другое»." : "Трат в ней нет.")
            }
        }
        .presentationDetents([.medium, .large])
    }

    private func save() {
        do {
            if var c = existing {
                c.name = name
                c.color = color
                try fin.updateCategory(c)
                dismiss()
            } else {
                let c = try fin.addCategory(name: name, color: color)
                dismiss()
                onCreated(c)
            }
        } catch {
            self.error = error.localizedDescription
        }
    }
}

// MARK: - I4 / I6 · Операции

struct OperationsView: View {
    enum Filter: String, CaseIterable { case all, expense, income }

    @EnvironmentObject private var fin: FinanceStore
    @State private var monthStart: Date
    @State private var filter: Filter = .all
    @State private var categoryFilter: UUID?
    @State private var sheet: TxSheet?
    @State private var deleting: Transaction?

    init(initialMonth: Date) {
        _monthStart = State(initialValue: initialMonth)
    }

    var body: some View {
        let _ = fin.revision
        let cats = fin.categories()
        let items = fin.transactions().filter { t in
            FinanceMath.inMonth(t.date, monthStart)
                && (filter == .all || t.kind.rawValue == filter.rawValue)
                && (categoryFilter == nil || t.categoryID == categoryFilter)
        }
        List {
            Section {
                Picker("Что показать", selection: $filter) {
                    Text("Все").tag(Filter.all)
                    Text("Траты").tag(Filter.expense)
                    Text("Поступления").tag(Filter.income)
                }
                .pickerStyle(.segmented)
                .accessibilityIdentifier("opsFilter")
                HStack {
                    Button { shift(-1) } label: { Image(systemName: "chevron.left") }.buttonStyle(.borderless)
                    Text(PlanMath.monthTitle(monthStart)).font(.subheadline.weight(.semibold))
                    Button { shift(1) } label: { Image(systemName: "chevron.right") }.buttonStyle(.borderless)
                    Spacer()
                    Menu {
                        Button("Все категории") { categoryFilter = nil }
                        ForEach(cats) { c in Button(c.name) { categoryFilter = c.id } }
                    } label: {
                        Text(categoryFilter.flatMap { id in cats.first { $0.id == id }?.name } ?? "Все категории")
                            .font(.subheadline)
                    }
                }
            }
            .listRowBackground(Color.clear)

            if items.isEmpty {
                Text("За этот месяц операций нет").foregroundStyle(Theme.secondaryText)
            }
            ForEach(FinanceMath.byDay(items)) { group in
                let total = group.items.reduce(Kopecks(0)) { $0 + $1.signed }
                Section {
                    ForEach(group.items) { t in
                        TxRow(tx: t, category: t.categoryID.flatMap { id in cats.first { $0.id == id } }, showTime: true)
                            .onTapGesture { sheet = .edit(t) }
                            .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                                Button("Удалить", role: .destructive) { deleting = t }
                                    .accessibilityIdentifier("swipeDeleteTx")
                            }
                    }
                } header: {
                    HStack {
                        Text(dayTitle(group.day))
                        Spacer()
                        Text(Money.text(total, sign: true)).monospacedDigit()
                            .foregroundStyle(total > 0 ? Theme.done : Theme.secondaryText)
                    }
                }
            }
        }
        .navigationTitle("Операции")
        .sheet(item: $sheet) { s in AddTransactionSheet(mode: s) }
        .confirmationDialog("Удалить операцию?", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
                            titleVisibility: .visible, presenting: deleting) { t in
            Button("Удалить", role: .destructive) { fin.deleteTransaction(t.id) }
                .accessibilityIdentifier("confirmSwipeDelete")
        } message: { t in
            Text((t.kind == .income ? Money.text(t.amount, sign: true) : "−" + Money.text(t.amount)) + (t.note.isEmpty ? "" : " · " + t.note))
        }
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button { sheet = .new(.expense) } label: { Label("Трата", systemImage: "minus.circle") }
                    Button { sheet = .new(.income) } label: { Label("Поступление", systemImage: "plus.circle") }
                } label: { Image(systemName: "ellipsis") }
            }
        }
    }

    private func shift(_ n: Int) {
        monthStart = RitmCalendar.calendar.date(byAdding: .month, value: n, to: monthStart)!
    }

    private func dayTitle(_ d: Date) -> String {
        let cal = RitmCalendar.calendar
        let wd = RitmCalendar.weekdayShort[RitmCalendar.weekdayIndex(d)].lowercased()
        if cal.isDateInToday(d) { return "Сегодня" }
        if cal.isDateInYesterday(d) { return "Вчера, \(wd) \(cal.component(.day, from: d))" }
        let s = "\(wd) \(cal.component(.day, from: d))"
        return s.prefix(1).uppercased() + s.dropFirst()
    }
}

// MARK: - I5 · Накопления

enum MoveSheetMode: Identifiable {
    case put(SavingsGoal)
    case take(SavingsGoal)
    var id: String {
        switch self {
        case .put(let g): return "put-" + g.id.uuidString
        case .take(let g): return "take-" + g.id.uuidString
        }
    }
}

enum GoalSheetMode: Identifiable {
    case new
    case edit(SavingsGoal)
    var id: String {
        switch self {
        case .new: return "new"
        case .edit(let g): return g.id.uuidString
        }
    }
}

struct SavingsView: View {
    @EnvironmentObject private var fin: FinanceStore
    @State private var moveSheet: MoveSheetMode?
    @State private var goalSheet: GoalSheetMode?

    var body: some View {
        let _ = fin.revision
        let goals = fin.goals()
        let moves = fin.moves()
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .firstTextBaseline) {
                    Text("Всего отложено").font(.subheadline).foregroundStyle(Theme.secondaryText)
                    Spacer()
                    Text(Money.text(FinanceMath.savedTotal(moves))).font(.title2.weight(.bold)).monospacedDigit()
                        .accessibilityIdentifier("savedTotal")
                }
                Text("«Отложить» уменьшает «Свободно» на обзоре. Деньги никуда не переводятся — это учёт.")
                    .font(.caption).foregroundStyle(Theme.secondaryText)

                if goals.isEmpty {
                    ContentUnavailableView("Целей пока нет", systemImage: "banknote",
                                           description: Text("«⋯» → «Новая цель»"))
                }
                ForEach(goals) { g in
                    SavingsCard(goal: g, moves: moves,
                                onPut: { moveSheet = .put(g) },
                                onTake: { moveSheet = .take(g) },
                                onOpen: { goalSheet = .edit(g) })
                }
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 24)
        }
        .navigationTitle("Накопления")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button { goalSheet = .new } label: { Label("Новая цель", systemImage: "plus") }
                        .accessibilityIdentifier("newSavingsGoal")
                } label: { Image(systemName: "ellipsis") }
                .accessibilityIdentifier("savingsMenu")
            }
        }
        .sheet(item: $moveSheet) { m in MoveSheet(mode: m) }
        .sheet(item: $goalSheet) { m in SavingsGoalSheet(mode: m) }
    }
}

struct SavingsCard: View {
    let goal: SavingsGoal
    let moves: [SavingsMove]
    let onPut: () -> Void
    let onTake: () -> Void
    let onOpen: () -> Void

    var body: some View {
        let saved = FinanceMath.saved(goal.id, moves)
        let p = min(1, Double(saved) / Double(max(goal.target, 1)))
        let color = Color(hex: goal.color)
        VStack(alignment: .leading, spacing: 8) {
            Button(action: onOpen) {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 8) {
                        Circle().fill(color).frame(width: 10, height: 10)
                        Text(goal.title).font(.headline).lineLimit(2)
                        Spacer()
                        Text("\(Int((p * 100).rounded()))%").font(.subheadline.weight(.bold)).foregroundStyle(color)
                    }
                    GeometryReader { geo in
                        ZStack(alignment: .leading) {
                            Capsule().fill(Color.white.opacity(0.1))
                            Capsule().fill(color).frame(width: geo.size.width * p)
                        }
                    }
                    .frame(height: 8)
                    HStack {
                        Text(Money.text(saved)).font(.subheadline.weight(.semibold)).monospacedDigit()
                        Spacer()
                        Text("из " + Money.text(goal.target)).font(.subheadline).foregroundStyle(Theme.secondaryText)
                    }
                    Text(paceText(saved)).font(.caption).foregroundStyle(Theme.secondaryText)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("savingsCard")

            HStack(spacing: 8) {
                Button(action: onPut) {
                    Text("+ Отложить").font(.subheadline.weight(.bold)).frame(maxWidth: .infinity)
                }
                .buttonStyle(.glassProminent)
                .tint(color)
                .accessibilityIdentifier("putButton")
                Button(action: onTake) {
                    Text("Взять").font(.subheadline.weight(.semibold)).frame(maxWidth: .infinity)
                }
                .secondaryGlass()
                .disabled(saved <= 0)
                .accessibilityIdentifier("takeButtonFin")
            }
            .padding(.top, 4)
        }
        .card()
    }

    private func paceText(_ saved: Kopecks) -> String {
        if saved >= goal.target { return "Цель набрана 🎉" }
        if let need = FinanceMath.monthlyNeeded(target: goal.target, saved: saved, deadline: goal.deadline), let d = goal.deadline {
            return "≈ \(Money.text(need)) в месяц, чтобы успеть к \(monthText(d))"
        }
        let thisMonth = moves.filter { $0.goalID == goal.id && FinanceMath.inMonth($0.date, RitmCalendar.startOfMonth(.now)) }
            .reduce(Kopecks(0)) { $0 + $1.amount }
        if let eta = FinanceMath.eta(target: goal.target, saved: saved, perMonth: thisMonth) {
            return "в этом месяце +\(Money.text(thisMonth)) · в таком темпе — к \(monthText(eta))"
        }
        return "без срока — откладываю, когда есть"
    }

    private func monthText(_ d: Date) -> String {
        let cal = RitmCalendar.calendar
        let names = ["январю", "февралю", "марту", "апрелю", "маю", "июню", "июлю", "августу", "сентябрю", "октябрю", "ноябрю", "декабрю"]
        return names[cal.component(.month, from: d) - 1] + " \(cal.component(.year, from: d))"
    }
}

// MARK: - I9 · Отложить / взять

struct MoveSheet: View {
    @EnvironmentObject private var fin: FinanceStore
    @Environment(\.dismiss) private var dismiss
    @State private var take: Bool
    @State private var amount = ""
    @State private var error: String?
    let goal: SavingsGoal

    init(mode: MoveSheetMode) {
        switch mode {
        case .put(let g): goal = g; _take = State(initialValue: false)
        case .take(let g): goal = g; _take = State(initialValue: true)
        }
    }

    var body: some View {
        let txs = fin.transactions()
        let moves = fin.moves()
        let free = FinanceMath.free(txs, moves)
        let saved = FinanceMath.saved(goal.id, moves)
        let k = Money.parse(amount) ?? 0
        let delta = take ? -k : k
        let pct: (Kopecks) -> Int = { s in Int((Double(s) * 100 / Double(max(goal.target, 1))).rounded()) }
        NavigationStack {
            VStack(spacing: 14) {
                Picker("Действие", selection: $take) {
                    Text("Отложить").tag(false)
                    Text("Взять").tag(true)
                }
                .pickerStyle(.segmented)
                .frame(maxWidth: 240)

                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(Keypad.display(amount)).font(.system(size: 46, weight: .bold)).monospacedDigit()
                        .foregroundStyle(amount.isEmpty ? Theme.secondaryText : .primary)
                        .accessibilityIdentifier("moveAmount")
                    Text("₽").font(.system(size: 30, weight: .medium)).foregroundStyle(Theme.secondaryText)
                }
                Text("свободно \(Money.text(free)) → \(Money.text(free - delta)) · цель \(pct(saved))% → \(pct(saved + delta))%")
                    .font(.footnote).monospacedDigit()
                    .foregroundStyle(free - delta < 0 ? Theme.alarm : Theme.secondaryText)
                    .multilineTextAlignment(.center)
                if let error {
                    Text(error).font(.subheadline).foregroundStyle(Theme.alarm)
                }
                KeypadView(onKey: { amount = Keypad.press($0, to: amount); error = nil }, extra: "000")
                Button {
                    save(delta)
                } label: {
                    Text(take ? "Взять \(Money.text(k))" : "Отложить \(Money.text(k))")
                        .font(.body.weight(.bold)).frame(maxWidth: .infinity)
                }
                .buttonStyle(.glassProminent)
                .tint(Color(hex: goal.color))
                .controlSize(.large)
                .disabled(k <= 0)
                .accessibilityIdentifier("saveMove")
            }
            .padding(16)
            .navigationTitle(goal.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Отмена") { dismiss() } }
            }
        }
        .presentationDetents([.large])
    }

    private func save(_ delta: Kopecks) {
        do {
            try fin.move(goal: goal.id, amount: delta)
            dismiss()
        } catch {
            self.error = error.localizedDescription
        }
    }
}

// MARK: - I8 · Цель накопления

struct SavingsGoalSheet: View {
    @EnvironmentObject private var fin: FinanceStore
    @Environment(\.dismiss) private var dismiss
    let mode: GoalSheetMode

    @State private var title: String
    @State private var target: String
    @State private var initial = ""
    @State private var hasDeadline: Bool
    @State private var deadline: Date
    @State private var color: UInt32
    @State private var error: String?
    @State private var confirmDelete = false

    init(mode: GoalSheetMode) {
        self.mode = mode
        switch mode {
        case .new:
            _title = State(initialValue: "")
            _target = State(initialValue: "")
            _hasDeadline = State(initialValue: false)
            _deadline = State(initialValue: Calendar.current.date(byAdding: .year, value: 1, to: .now) ?? .now)
            _color = State(initialValue: FinanceDefaults.palette[4])
        case .edit(let g):
            _title = State(initialValue: g.title)
            _target = State(initialValue: String(g.target / 100))
            _hasDeadline = State(initialValue: g.deadline != nil)
            _deadline = State(initialValue: g.deadline ?? .now)
            _color = State(initialValue: g.color)
        }
    }

    private var existing: SavingsGoal? {
        if case .edit(let g) = mode { return g }
        return nil
    }

    var body: some View {
        let saved = existing.map { FinanceMath.saved($0.id, fin.moves()) } ?? (Money.parse(initial) ?? 0)
        let need = FinanceMath.monthlyNeeded(target: Money.parse(target) ?? 0, saved: saved, deadline: hasDeadline ? deadline : nil)
        NavigationStack {
            Form {
                Section {
                    TextField("Название, например «Машина»", text: $title)
                        .font(.body.weight(.semibold))
                        .accessibilityIdentifier("savingsTitle")
                    HStack {
                        Text("Сколько нужно")
                        TextField("0", text: $target).keyboardType(.decimalPad).multilineTextAlignment(.trailing)
                            .accessibilityIdentifier("savingsTarget")
                        Text("₽").foregroundStyle(Theme.secondaryText)
                    }
                    if existing == nil {
                        HStack {
                            Text("Уже есть")
                            TextField("0", text: $initial).keyboardType(.decimalPad).multilineTextAlignment(.trailing)
                            Text("₽").foregroundStyle(Theme.secondaryText)
                        }
                    }
                }
                Section {
                    Toggle("Есть срок", isOn: $hasDeadline)
                    if hasDeadline {
                        DatePicker("К сроку", selection: $deadline, in: Date.now..., displayedComponents: .date)
                    }
                } footer: {
                    if let need {
                        Text("≈ \(Money.text(need)) в месяц, чтобы успеть к сроку.")
                    } else {
                        Text("Срок необязателен — без него просто копишь.")
                    }
                }
                Section("Цвет") {
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: 6), spacing: 12) {
                        ForEach(FinanceDefaults.palette, id: \.self) { c in
                            Button { color = c } label: {
                                Circle().fill(Color(hex: c)).frame(width: 30, height: 30)
                                    .overlay { if c == color { Circle().strokeBorder(.white, lineWidth: 3).padding(-4) } }
                                    .frame(maxWidth: .infinity, minHeight: 40)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                if let error {
                    Section { Text(error).foregroundStyle(Theme.alarm) }
                }
                if existing != nil {
                    Section {
                        Button("Удалить цель", role: .destructive) { confirmDelete = true }
                    } footer: {
                        Text("Отложенное вернётся в «Свободно».")
                    }
                }
            }
            .navigationTitle(existing == nil ? "Новая цель" : "Цель")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Отмена") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Сохранить", action: save).accessibilityIdentifier("saveSavingsGoal")
                }
            }
            .confirmationDialog("Удалить цель?", isPresented: $confirmDelete, titleVisibility: .visible) {
                Button("Удалить", role: .destructive) {
                    if let id = existing?.id { fin.deleteGoal(id) }
                    dismiss()
                }
            }
        }
    }

    private func save() {
        guard let t = Money.parse(target), t > 0 else { error = "Укажи, сколько нужно"; return }
        var g = existing ?? SavingsGoal(title: title, target: t, color: color)
        g.title = title
        g.target = t
        g.color = color
        g.deadline = hasDeadline ? RitmCalendar.startOfMonth(deadline) : nil
        do {
            if existing == nil { try fin.addGoal(g, initial: Money.parse(initial) ?? 0) } else { try fin.updateGoal(g) }
            dismiss()
        } catch {
            self.error = error.localizedDescription
        }
    }
}
