import Foundation

// Финансы: операции (траты и поступления), категории трат, цели накоплений и движения по ним.
// Деньги храним в копейках (Int64): без ошибок округления, которые даёт Double.

typealias Kopecks = Int64

enum TxKind: String, Codable, Sendable, CaseIterable {
    case expense, income
    var title: String { self == .expense ? "Трата" : "Поступление" }
}

/// Категория трат. У поступлений категорий нет.
struct FinCategory: Equatable, Identifiable, Sendable {
    var id: UUID
    var name: String
    /// 0xRRGGBB
    var color: UInt32
    /// Своя — создана руками, её можно переименовать и удалить
    var isCustom: Bool
    var order: Int

    init(id: UUID = UUID(), name: String, color: UInt32, isCustom: Bool = true, order: Int = 0) {
        self.id = id
        self.name = name
        self.color = color
        self.isCustom = isCustom
        self.order = order
    }
}

struct Transaction: Equatable, Identifiable, Sendable {
    var id: UUID
    var kind: TxKind
    /// Всегда положительная, знак задаёт kind
    var amount: Kopecks
    /// Только у трат; nil — «Другое» (если категорию удалили)
    var categoryID: UUID?
    var date: Date
    var note: String
    var createdAt: Date

    init(id: UUID = UUID(), kind: TxKind, amount: Kopecks, categoryID: UUID? = nil, date: Date = .now,
         note: String = "", createdAt: Date = .now) {
        self.id = id
        self.kind = kind
        self.amount = amount
        self.categoryID = categoryID
        self.date = date
        self.note = note
        self.createdAt = createdAt
    }

    /// Вклад в остаток: поступление +, трата −
    var signed: Kopecks { kind == .income ? amount : -amount }
}

struct SavingsGoal: Equatable, Identifiable, Sendable {
    var id: UUID
    var title: String
    var target: Kopecks
    /// Срок — первое число месяца; nil — копим без срока
    var deadline: Date?
    var color: UInt32
    var createdAt: Date

    init(id: UUID = UUID(), title: String, target: Kopecks, deadline: Date? = nil, color: UInt32, createdAt: Date = .now) {
        self.id = id
        self.title = title
        self.target = target
        self.deadline = deadline
        self.color = color
        self.createdAt = createdAt
    }
}

/// «Отложил» (+) или «взял» (−) по цели. Деньги никуда не переводятся — это учёт: меняется «Свободно».
struct SavingsMove: Equatable, Identifiable, Sendable {
    var id: UUID
    var goalID: UUID
    var amount: Kopecks
    var date: Date

    init(id: UUID = UUID(), goalID: UUID, amount: Kopecks, date: Date = .now) {
        self.id = id
        self.goalID = goalID
        self.amount = amount
        self.date = date
    }
}

enum FinanceError: Error, Equatable, LocalizedError {
    case amountNotPositive
    case emptyTitle
    case takeMoreThanSaved(Kopecks)
    case categoryNameTaken
    case builtInCategory

    var errorDescription: String? {
        switch self {
        case .amountNotPositive: return "Сумма должна быть больше нуля"
        case .emptyTitle: return "Нужно название"
        case .takeMoreThanSaved(let s): return "В цели только \(Money.text(s))"
        case .categoryNameTaken: return "Категория с таким названием уже есть"
        case .builtInCategory: return "Стандартную категорию удалить нельзя"
        }
    }
}

// MARK: - деньги

enum Money {
    /// «1 240 ₽», «1 240,50 ₽», «−380 ₽»; sign — ставить «+» у положительных
    static func text(_ k: Kopecks, sign: Bool = false) -> String {
        let neg = k < 0
        let a = abs(k)
        let rub = a / 100, kop = a % 100
        var s = group(rub)
        if kop != 0 { s += String(format: ",%02lld", kop) }
        let prefix = neg ? "−" : (sign && k > 0 ? "+" : "")
        return prefix + s + "\u{00A0}₽"
    }

    /// Разряды через узкий неразрывный пробел: 1 240 000
    static func group(_ n: Int64) -> String {
        let digits = Array(String(n))
        var out = ""
        for (i, ch) in digits.enumerated() {
            if i > 0 && (digits.count - i) % 3 == 0 { out += "\u{202F}" }
            out.append(ch)
        }
        return out
    }

    /// Ввод с клавиатуры: «1240», «1240,5» → копейки; nil — пусто или мусор
    static func parse(_ s: String) -> Kopecks? {
        let t = s.replacingOccurrences(of: " ", with: "").replacingOccurrences(of: "\u{202F}", with: "")
            .replacingOccurrences(of: ".", with: ",")
        guard !t.isEmpty else { return nil }
        let parts = t.split(separator: ",", omittingEmptySubsequences: false)
        guard parts.count <= 2, let r = Int64(parts[0].isEmpty ? "0" : String(parts[0])) else { return nil }
        var kop: Int64 = 0
        if parts.count == 2 {
            let f = String(parts[1].prefix(2))
            guard f.allSatisfy(\.isNumber) else { return nil }
            kop = f.isEmpty ? 0 : (Int64(f.count == 1 ? f + "0" : f) ?? 0)
        }
        return r * 100 + kop
    }

    /// Число из JSON (1240 или 1240.5) → копейки, с округлением до копейки
    static func fromJSON(_ d: Double) -> Kopecks { Kopecks((d * 100).rounded()) }

    /// Копейки → число для JSON: 1240 или 1240.5
    static func toJSON(_ k: Kopecks) -> Double { Double(k) / 100 }
}

/// Набор цифр на своей клавиатуре: «1 240», запятая, до двух знаков после неё
enum Keypad {
    static func press(_ key: String, to s: String, maxDigits: Int = 9) -> String {
        switch key {
        case "⌫": return String(s.dropLast())
        case ",":
            if s.contains(",") { return s }
            return (s.isEmpty ? "0" : s) + ","
        case "000":
            if s.isEmpty || s.contains(",") { return s }
            return press("0", to: press("0", to: press("0", to: s, maxDigits: maxDigits), maxDigits: maxDigits), maxDigits: maxDigits)
        default:
            guard key.count == 1, key.first!.isNumber else { return s }
            if let comma = s.firstIndex(of: ",") {
                if s[s.index(after: comma)...].count >= 2 { return s }
                return s + key
            }
            if s == "0" { return key }
            if s.count >= maxDigits { return s }
            return s + key
        }
    }

    /// Как показывать набранное: разряды через пробел
    static func display(_ s: String) -> String {
        guard !s.isEmpty else { return "0" }
        let parts = s.split(separator: ",", omittingEmptySubsequences: false)
        let whole = Money.group(Int64(parts[0]) ?? 0)
        return parts.count == 2 ? whole + "," + parts[1] : whole
    }
}

// MARK: - расчёты

enum FinanceMath {
    /// Сколько отложено в цели сейчас
    static func saved(_ goalID: UUID, _ moves: [SavingsMove]) -> Kopecks {
        moves.filter { $0.goalID == goalID }.reduce(0) { $0 + $1.amount }
    }

    /// Всего лежит во всех целях
    static func savedTotal(_ moves: [SavingsMove]) -> Kopecks { moves.reduce(0) { $0 + $1.amount } }

    /// Остаток за всё время: все поступления − все траты
    static func balance(_ txs: [Transaction]) -> Kopecks { txs.reduce(0) { $0 + $1.signed } }

    /// «Свободно» за всё время: остаток минус то, что лежит в целях
    static func free(_ txs: [Transaction], _ moves: [SavingsMove]) -> Kopecks { balance(txs) - savedTotal(moves) }

    static func inMonth(_ d: Date, _ monthStart: Date, _ cal: Calendar = RitmCalendar.calendar) -> Bool {
        cal.isDate(d, equalTo: monthStart, toGranularity: .month)
    }

    struct MonthTotals: Equatable {
        var income: Kopecks
        var expense: Kopecks
        /// Отложено за месяц минус взято за месяц
        var savedNet: Kopecks
    }

    static func month(_ monthStart: Date, _ txs: [Transaction], _ moves: [SavingsMove],
                      _ cal: Calendar = RitmCalendar.calendar) -> MonthTotals {
        let t = txs.filter { inMonth($0.date, monthStart, cal) }
        return MonthTotals(income: t.filter { $0.kind == .income }.reduce(0) { $0 + $1.amount },
                           expense: t.filter { $0.kind == .expense }.reduce(0) { $0 + $1.amount },
                           savedNet: moves.filter { inMonth($0.date, monthStart, cal) }.reduce(0) { $0 + $1.amount })
    }

    struct Slice: Equatable, Identifiable {
        var id: UUID?            // nil — «Другое» без категории
        var name: String
        var color: UInt32
        var amount: Kopecks
    }

    /// Траты месяца по категориям, от большей к меньшей; траты без категории идут в «Другое»
    static func byCategory(_ monthStart: Date, _ txs: [Transaction], _ cats: [FinCategory],
                           _ cal: Calendar = RitmCalendar.calendar) -> [Slice] {
        let byID = Dictionary(cats.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let other = cats.first { !$0.isCustom && $0.name == FinanceDefaults.otherName }
        var sums: [UUID?: Kopecks] = [:]
        for t in txs where t.kind == .expense && inMonth(t.date, monthStart, cal) {
            let key = t.categoryID.flatMap { byID[$0] != nil ? $0 : nil } ?? other?.id
            sums[key, default: 0] += t.amount
        }
        return sums.map { id, sum in
            let c = id.flatMap { byID[$0] }
            return Slice(id: id, name: c?.name ?? FinanceDefaults.otherName, color: c?.color ?? FinanceDefaults.otherColor, amount: sum)
        }
        .sorted { $0.amount != $1.amount ? $0.amount > $1.amount : $0.name < $1.name }
    }

    /// Доли в процентах с округлением так, чтобы сумма была ровно 100
    static func percents(_ slices: [Slice]) -> [Int] {
        let total = slices.reduce(0) { $0 + $1.amount }
        guard total > 0 else { return slices.map { _ in 0 } }
        let raw = slices.map { Double($0.amount) * 100 / Double(total) }
        var floors = raw.map { Int($0) }
        var rest = 100 - floors.reduce(0, +)
        for i in raw.indices.sorted(by: { (raw[$0] - Double(floors[$0])) > (raw[$1] - Double(floors[$1])) }) where rest > 0 {
            floors[i] += 1
            rest -= 1
        }
        return floors
    }

    /// Сколько откладывать в месяц, чтобы успеть к сроку. nil — срока нет, цель набрана или срок прошёл
    static func monthlyNeeded(target: Kopecks, saved: Kopecks, deadline: Date?, now: Date = .now,
                              _ cal: Calendar = RitmCalendar.calendar) -> Kopecks? {
        guard let deadline, saved < target else { return nil }
        let from = RitmCalendar.startOfMonth(now, cal), to = RitmCalendar.startOfMonth(deadline, cal)
        let months = (cal.dateComponents([.month], from: from, to: to).month ?? 0) + 1
        guard months > 0 else { return nil }
        let left = target - saved
        return (left + Kopecks(months) - 1) / Kopecks(months)
    }

    /// Месяц, к которому наберётся цель в темпе «отложено в этом месяце»; nil — темпа нет или уже набрано
    static func eta(target: Kopecks, saved: Kopecks, perMonth: Kopecks, now: Date = .now,
                    _ cal: Calendar = RitmCalendar.calendar) -> Date? {
        guard perMonth > 0, saved < target else { return nil }
        let months = Int((target - saved + perMonth - 1) / perMonth)
        return cal.date(byAdding: .month, value: months, to: RitmCalendar.startOfMonth(now, cal))
    }

    struct DayGroup: Identifiable, Equatable {
        var day: Date
        var items: [Transaction]
        var id: Date { day }
    }

    /// Операции по дням, свежие сверху
    static func byDay(_ txs: [Transaction], _ cal: Calendar = RitmCalendar.calendar) -> [DayGroup] {
        let groups = Dictionary(grouping: txs) { cal.startOfDay(for: $0.date) }
        return groups.keys.sorted(by: >).map { d in
            DayGroup(day: d, items: groups[d]!.sorted { $0.date != $1.date ? $0.date > $1.date : $0.createdAt > $1.createdAt })
        }
    }
}

enum FinanceDefaults {
    static let otherName = "Другое"
    static let otherColor: UInt32 = 0x9AA0A8

    /// Стартовые категории — создаются при первом запуске
    static let categories: [(String, UInt32)] = [
        ("Еда", 0xFACC15), ("Развлечения", 0xF472B6), ("Одежда", 0x2DD4BF), ("Транспорт", 0x5B9BFF),
        ("Подписки", 0xA78BFA), ("Здоровье", 0x4ADE80), (otherName, otherColor)
    ]

    /// Палитра для своих категорий и целей
    static let palette: [UInt32] = [0xFACC15, 0xF472B6, 0x2DD4BF, 0x5B9BFF, 0xA78BFA, 0x4ADE80,
                                    0xFB923C, 0xF87171, 0x38BDF8, 0xE879F9, 0xA3E635, 0x9AA0A8]
}

// MARK: - JSON

/// Файл финансов. Отдельный от задач: {"format":"ritm-finance","version":1,...}
struct FinanceFile: Codable {
    var format: String
    var version: Int
    var mode: String?
    var categories: [FinCategoryDTO]?
    var transactions: [TransactionDTO]?
    var savings: [SavingsDTO]?
}

struct FinCategoryDTO: Codable, Equatable {
    var id: String?
    var name: String?
    var color: String?
}

struct TransactionDTO: Codable, Equatable {
    var id: String?
    var type: String?
    var amount: Double?
    var category: String?
    var date: String?
    var note: String?
}

struct SavingsDTO: Codable, Equatable {
    var id: String?
    var title: String?
    var target: Double?
    var deadline: String?
    var color: String?
    var moves: [MoveDTO]?
}

struct MoveDTO: Codable, Equatable {
    var id: String?
    var amount: Double?
    var date: String?
}

struct FinanceImportPlan: Equatable {
    var mode: ImportMode
    var categories: [FinCategory]
    var transactions: [Transaction]
    var goals: [SavingsGoal]
    /// Движения целей из файла — заменяют движения этих целей целиком
    var moves: [SavingsMove]
    var newTx = 0, updatedTx = 0, newGoals = 0, updatedGoals = 0, newCats = 0
}

enum FinanceImporter {
    static let format = "ritm-finance"
    static let version = 1

    static let topKeys: Set<String> = ["format", "version", "mode", "categories", "transactions", "savings"]
    static let catKeys: Set<String> = ["id", "name", "color"]
    static let txKeys: Set<String> = ["id", "type", "amount", "category", "date", "note"]
    static let goalKeys: Set<String> = ["id", "title", "target", "deadline", "color", "moves"]
    static let moveKeys: Set<String> = ["id", "amount", "date"]

    static func plan(_ data: Data, categories existingCats: [FinCategory], transactions existingTx: [Transaction],
                     goals existingGoals: [SavingsGoal], moves existingMoves: [SavingsMove], now: Date = .now,
                     _ cal: Calendar = RitmCalendar.calendar) -> Result<FinanceImportPlan, ImportFailure> {
        let file: FinanceFile
        do {
            file = try JSONDecoder().decode(FinanceFile.self, from: data)
        } catch {
            return .failure(ImportFailure(messages: ["Файл не похож на JSON финансов «Ритма»: нужны поля format и version"]))
        }
        var errors = unknownFieldErrors(data)
        if file.format != format { errors.append("format должен быть «\(format)», а не «\(file.format)»") }
        if file.version != version { errors.append("Версия \(file.version) не поддерживается, нужна \(version)") }
        let mode: ImportMode
        if let m = file.mode {
            guard let p = ImportMode(rawValue: m) else {
                return .failure(ImportFailure(messages: ["mode должен быть merge или replace, а не «\(m)»"]))
            }
            mode = p
        } else { mode = .merge }

        // --- категории: в replace сохраняются стандартные, свои — из файла
        var cats: [FinCategory] = mode == .merge ? existingCats : existingCats.filter { !$0.isCustom }
        var catsOut: [FinCategory] = []
        var newCats = 0
        for (i, dto) in (file.categories ?? []).enumerated() {
            let name = (dto.name ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let label = name.isEmpty ? "Категория \(i + 1)" : "Категория \(i + 1) «\(name)»"
            if name.isEmpty { errors.append("\(label): нет name"); continue }
            var color = FinanceDefaults.palette[i % FinanceDefaults.palette.count]
            if let raw = dto.color {
                guard let c = parseColor(raw) else { errors.append("\(label): color «\(raw)» — нужен вид #RRGGBB"); continue }
                color = c
            }
            var id = UUID()
            if let raw = dto.id {
                guard let u = UUID(uuidString: raw) else { errors.append("\(label): id «\(raw)» — не UUID"); continue }
                id = u
            }
            if let i = cats.firstIndex(where: { $0.id == id || $0.name.lowercased() == name.lowercased() }) {
                // уже есть — обновим цвет (и имя, если совпал id)
                cats[i].color = color
                if cats[i].id == id && cats[i].isCustom { cats[i].name = name }
                catsOut.append(cats[i])
            } else {
                let c = FinCategory(id: id, name: name, color: color, isCustom: true, order: cats.count)
                cats.append(c)
                catsOut.append(c)
                newCats += 1
            }
        }
        func category(_ ref: String) -> FinCategory? {
            if let u = UUID(uuidString: ref) { return cats.first { $0.id == u } }
            return cats.first { $0.name.lowercased() == ref.trimmingCharacters(in: .whitespaces).lowercased() }
        }

        // --- операции
        let txByID = Dictionary(existingTx.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        var txOut: [Transaction] = []
        var seen = Set<UUID>()
        var newTx = 0, updatedTx = 0
        for (i, dto) in (file.transactions ?? []).enumerated() {
            let label = "Операция \(i + 1)" + (dto.note.map { $0.isEmpty ? "" : " «\($0)»" } ?? "")
            var e: [String] = []
            guard let typeRaw = dto.type, let kind = TxKind(rawValue: typeRaw) else {
                errors.append("\(label): type должен быть expense или income"); continue
            }
            guard let a = dto.amount, a > 0 else { errors.append("\(label): amount должен быть числом больше нуля"); continue }
            var date = now
            if let raw = dto.date {
                if let d = parseDate(raw, cal) { date = d } else { e.append("\(label): date «\(raw)» — нужен ISO 8601 (2026-12-12T19:40:00+03:00) или день 2026-12-12") }
            }
            var catID: UUID?
            if kind == .expense {
                if let ref = dto.category {
                    if let c = category(ref) { catID = c.id }
                    else { e.append("\(label): категории «\(ref)» нет — есть: " + cats.map(\.name).joined(separator: ", ") + ". Новую опиши в categories") }
                } else {
                    catID = cats.first { !$0.isCustom && $0.name == FinanceDefaults.otherName }?.id
                }
            } else if dto.category != nil {
                e.append("\(label): у поступлений нет категорий — убери category")
            }
            var id = UUID()
            var old: Transaction?
            if let raw = dto.id {
                if let u = UUID(uuidString: raw) { id = u; if mode == .merge { old = txByID[u] } }
                else { e.append("\(label): id «\(raw)» — не UUID") }
            }
            if seen.contains(id) { e.append("\(label): id повторяется в файле") }
            seen.insert(id)
            if !e.isEmpty { errors += e; continue }
            txOut.append(Transaction(id: id, kind: kind, amount: Money.fromJSON(a), categoryID: catID, date: date,
                                     note: (dto.note ?? old?.note ?? "").trimmingCharacters(in: .whitespacesAndNewlines),
                                     createdAt: old?.createdAt ?? TaskImporter.orderStamp(now, i)))
            if old != nil { updatedTx += 1 } else { newTx += 1 }
        }

        // --- цели и движения
        let goalByID = Dictionary(existingGoals.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        var goalsOut: [SavingsGoal] = []
        var movesOut: [SavingsMove] = []
        var newGoals = 0, updatedGoals = 0
        for (i, dto) in (file.savings ?? []).enumerated() {
            let title = (dto.title ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let label = title.isEmpty ? "Цель \(i + 1)" : "Цель \(i + 1) «\(title)»"
            var e: [String] = []
            if title.isEmpty { e.append("\(label): нет title") }
            guard let t = dto.target, t > 0 else { errors += e + ["\(label): target должен быть больше нуля"]; continue }
            var id = UUID()
            var old: SavingsGoal?
            if let raw = dto.id {
                if let u = UUID(uuidString: raw) { id = u; if mode == .merge { old = goalByID[u] } }
                else { e.append("\(label): id «\(raw)» — не UUID") }
            }
            var deadline: Date?
            if let raw = dto.deadline {
                if let d = parseDate(raw, cal) { deadline = RitmCalendar.startOfMonth(d, cal) }
                else { e.append("\(label): deadline «\(raw)» — нужна дата вида 2027-12-01") }
            }
            var color = old?.color ?? FinanceDefaults.palette[(i + 4) % FinanceDefaults.palette.count]
            if let raw = dto.color {
                if let c = parseColor(raw) { color = c } else { e.append("\(label): color «\(raw)» — нужен вид #RRGGBB") }
            }
            var moves: [SavingsMove] = []
            var running: Kopecks = 0
            for (j, m) in (dto.moves ?? []).enumerated() {
                guard let a = m.amount, a != 0 else { e.append("\(label), движение \(j + 1): amount не может быть нулём"); continue }
                var d = now
                if let raw = m.date {
                    if let p = parseDate(raw, cal) { d = p } else { e.append("\(label), движение \(j + 1): date «\(raw)» — нужен ISO 8601") }
                }
                var mid = UUID()
                if let raw = m.id {
                    if let u = UUID(uuidString: raw) { mid = u } else { e.append("\(label), движение \(j + 1): id «\(raw)» — не UUID") }
                }
                moves.append(SavingsMove(id: mid, goalID: id, amount: Money.fromJSON(a), date: d))
            }
            for m in moves.sorted(by: { $0.date < $1.date }) {
                running += m.amount
                if running < 0 { e.append("\(label): по движениям взято больше, чем было отложено"); break }
            }
            if !e.isEmpty { errors += e; continue }
            goalsOut.append(SavingsGoal(id: id, title: title, target: Money.fromJSON(t), deadline: deadline ?? (dto.deadline == nil ? old?.deadline : nil),
                                        color: color, createdAt: old?.createdAt ?? TaskImporter.orderStamp(now, i)))
            if dto.moves != nil { movesOut += moves }
            else if let old { movesOut += existingMoves.filter { $0.goalID == old.id } }
            if old != nil { updatedGoals += 1 } else { newGoals += 1 }
        }

        if (file.transactions ?? []).isEmpty && (file.savings ?? []).isEmpty && (file.categories ?? []).isEmpty {
            errors.append("В файле нет ни операций, ни целей, ни категорий")
        }
        if !errors.isEmpty { return .failure(ImportFailure(messages: errors)) }
        var plan = FinanceImportPlan(mode: mode, categories: catsOut, transactions: txOut, goals: goalsOut, moves: movesOut)
        plan.newTx = newTx; plan.updatedTx = updatedTx; plan.newGoals = newGoals; plan.updatedGoals = updatedGoals; plan.newCats = newCats
        return .success(plan)
    }

    static func unknownFieldErrors(_ data: Data) -> [String] {
        guard let top = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return [] }
        var out: [String] = []
        func check(_ obj: [String: Any], _ allowed: Set<String>, _ label: String) {
            for key in obj.keys.sorted() where !allowed.contains(key) {
                let hint = TaskImporter.closest(key, in: allowed).map { " — может, \($0)?" } ?? ""
                out.append("\(label): неизвестное поле «\(key)»\(hint)")
            }
        }
        check(top, topKeys, "Файл")
        for (i, c) in ((top["categories"] as? [Any]) ?? []).enumerated() {
            if let c = c as? [String: Any] { check(c, catKeys, "Категория \(i + 1)") }
        }
        for (i, t) in ((top["transactions"] as? [Any]) ?? []).enumerated() {
            if let t = t as? [String: Any] { check(t, txKeys, "Операция \(i + 1)") }
        }
        for (i, g) in ((top["savings"] as? [Any]) ?? []).enumerated() {
            guard let g = g as? [String: Any] else { continue }
            check(g, goalKeys, "Цель \(i + 1)")
            for (j, m) in ((g["moves"] as? [Any]) ?? []).enumerated() {
                if let m = m as? [String: Any] { check(m, moveKeys, "Цель \(i + 1), движение \(j + 1)") }
            }
        }
        return out
    }

    /// ISO 8601 с поясом, или просто день «2026-12-12» (полдень по Москве — чтобы не уехать в соседний день)
    static func parseDate(_ s: String, _ cal: Calendar) -> Date? {
        if let d = TaskImporter.parseDateTime(s) { return d }
        if let d = TaskImporter.parseDay(s, cal) { return cal.date(byAdding: .hour, value: 12, to: d) }
        return nil
    }

    static func parseColor(_ s: String) -> UInt32? {
        var t = s.trimmingCharacters(in: .whitespaces)
        if t.hasPrefix("#") { t.removeFirst() }
        guard t.count == 6, let v = UInt32(t, radix: 16) else { return nil }
        return v
    }

    static func colorString(_ v: UInt32) -> String { String(format: "#%06X", v) }
}

enum FinanceExporter {
    static func export(categories: [FinCategory], transactions: [Transaction], goals: [SavingsGoal], moves: [SavingsMove],
                       timeZone: TimeZone = .current) throws -> Data {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        f.timeZone = timeZone
        var cal = RitmCalendar.calendar
        cal.timeZone = timeZone
        func day(_ d: Date) -> String {
            let c = cal.dateComponents([.year, .month, .day], from: d)
            return String(format: "%04d-%02d-%02d", c.year!, c.month!, c.day!)
        }
        let byID = Dictionary(categories.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let cats = categories.sorted { $0.order < $1.order }.map {
            FinCategoryDTO(id: $0.id.uuidString, name: $0.name, color: FinanceImporter.colorString($0.color))
        }
        let txs = transactions.sorted { $0.date != $1.date ? $0.date < $1.date : $0.createdAt < $1.createdAt }.map { t in
            TransactionDTO(id: t.id.uuidString, type: t.kind.rawValue, amount: Money.toJSON(t.amount),
                           category: t.kind == .expense ? (t.categoryID.flatMap { byID[$0]?.name } ?? FinanceDefaults.otherName) : nil,
                           date: f.string(from: t.date), note: t.note.isEmpty ? nil : t.note)
        }
        let gs = goals.sorted { $0.createdAt < $1.createdAt }.map { g in
            SavingsDTO(id: g.id.uuidString, title: g.title, target: Money.toJSON(g.target), deadline: g.deadline.map(day),
                       color: FinanceImporter.colorString(g.color),
                       moves: moves.filter { $0.goalID == g.id }.sorted { $0.date < $1.date }
                        .map { MoveDTO(id: $0.id.uuidString, amount: Money.toJSON($0.amount), date: f.string(from: $0.date)) })
        }
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return try enc.encode(FinanceFile(format: FinanceImporter.format, version: FinanceImporter.version, mode: nil,
                                          categories: cats, transactions: txs, savings: gs))
    }
}

/// Инструкция для Claude — копируется кнопкой во вкладке «Финансы»
enum FinanceInstruction {
    static func text(categories: [FinCategory], now: Date = .now, _ cal: Calendar = RitmCalendar.calendar) -> String {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        f.timeZone = cal.timeZone
        let names = categories.sorted { $0.order < $1.order }.map(\.name).joined(separator: ", ")
        return """
        Сделай JSON для импорта финансов в моё приложение «Ритм».
        Сейчас: \(f.string(from: now)).
        Формат: {"format":"ritm-finance","version":1,"mode":"merge","transactions":[...]}.
        Операция: type — expense (трата) или income (поступление); amount — сумма в рублях числом, больше нуля (1240 или 1240.5);
        category — только у трат, одна из: \(names); date — ISO 8601 с +03:00 или просто день 2026-12-12; note — заметка, например магазин.
        Новая категория — добавь в "categories": [{"name":"Кофе","color":"#FB923C"}] и используй её имя в category.
        Цели накоплений (если прошу): "savings": [{"title":"Машина","target":500000,"deadline":"2027-12-01","moves":[{"amount":20000,"date":"2026-12-12"}]}]; amount в moves: + отложил, − взял.
        Правила: только эти поля — лишнее импорт не примет; id не придумывай; не дублируй операции, которые я уже вносил. Верни только JSON, без пояснений.
        Операции:
        """
    }
}
