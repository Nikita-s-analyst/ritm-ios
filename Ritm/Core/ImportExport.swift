import Foundation

/// Формат файла импорта/экспорта. Описание для людей и Claude — docs/import-format.md
struct TaskFile: Codable {
    var schema: Int
    var mode: String?
    var goals: [GoalDTO]?
    var tasks: [TaskDTO]?
}

struct GoalDTO: Codable, Equatable {
    var id: String?
    var title: String?
    var notes: String?
    var stages: [StageDTO]?
    var createdAt: String?
    /// Цвет из палитры: violet, teal, pink, yellow, green, indigo (schema 3)
    var color: String?
}

struct StageDTO: Codable, Equatable {
    var id: String?
    var title: String?
    var condition: String?
    /// Этап уже закрыт. Закрытые этапы — подряд с первого.
    var closed: Bool?
    var closedAt: String?
}

struct TaskDTO: Codable, Equatable {
    var id: String?
    var title: String?
    var notes: String?
    var status: String?
    var startAt: String?
    var dueAt: String?
    var soft: SoftDTO?
    var takenAt: String?
    var completedAt: String?
    var createdAt: String?
    /// id или название цели — из этого же файла или уже существующей
    var goal: String?
    /// Номер этапа в цели, с 1
    var stage: Int?
    /// Итог задачи (schema 3)
    var result: String?
    /// Чек-лист (schema 3)
    var checklist: [CheckDTO]?
}

struct CheckDTO: Codable, Equatable {
    var text: String?
    var done: Bool?
}

struct SoftDTO: Codable, Equatable {
    var kind: String
    var start: String
}

enum ImportMode: String {
    case merge, replace
}

/// Что получится после импорта. Ничего не применяет само — применяет хранилище целиком или никак.
struct ImportPlan: Equatable {
    var mode: ImportMode
    /// Новые и обновлённые цели
    var goals: [GoalSnapshot] = []
    /// Новые и обновлённые задачи (обновлённые — с тем же id)
    var upserts: [TaskSnapshot]
    var newCount: Int
    var updatedCount: Int
    var newGoals = 0
    var updatedGoals = 0
}

struct ImportFailure: Error, Equatable, LocalizedError {
    var messages: [String]
    var errorDescription: String? { messages.joined(separator: "\n") }
}

enum TaskImporter {
    static let currentSchema = 3
    static let supportedSchemas: Set<Int> = [1, 2, 3]

    static func plan(_ data: Data, existing: [TaskSnapshot], existingGoals: [GoalSnapshot] = [], now: Date = .now,
                     _ cal: Calendar = RitmCalendar.calendar) -> Result<ImportPlan, ImportFailure> {
        let file: TaskFile
        do {
            file = try JSONDecoder().decode(TaskFile.self, from: data)
        } catch {
            return .failure(ImportFailure(messages: ["Файл не похож на JSON трекера: \(describe(error))"]))
        }
        var errors: [String] = unknownFieldErrors(data)
        if !supportedSchemas.contains(file.schema) {
            errors.append("Версия схемы \(file.schema) не поддерживается, нужна 1, 2 или 3")
        }
        let mode: ImportMode
        if let m = file.mode {
            guard let parsed = ImportMode(rawValue: m) else {
                return .failure(ImportFailure(messages: ["mode должен быть merge или replace, а не «\(m)»"]))
            }
            mode = parsed
        } else {
            mode = .merge
        }
        let fileTasks = file.tasks ?? []
        let fileGoals = file.goals ?? []
        if fileTasks.isEmpty && fileGoals.isEmpty { errors.append("В файле нет ни задач, ни целей") }
        if file.schema == 1 && !fileGoals.isEmpty { errors.append("Цели появились в schema 2 — поставь \"schema\": 2") }

        // --- цели
        let goalsByID = Dictionary(existingGoals.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        var goalsOut: [GoalSnapshot] = []
        var newGoals = 0, updatedGoals = 0
        var seenGoals = Set<UUID>()
        for (i, dto) in fileGoals.enumerated() {
            let title = (dto.title ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let label = title.isEmpty ? "Цель \(i + 1)" : "Цель \(i + 1) «\(title)»"
            var e: [String] = []
            if title.isEmpty { e.append("\(label): нет title") }
            var id = UUID()
            var old: GoalSnapshot?
            if let raw = dto.id {
                if let u = UUID(uuidString: raw) { id = u; if mode == .merge { old = goalsByID[u] } }
                else { e.append("\(label): id «\(raw)» — не UUID") }
            }
            if seenGoals.contains(id) { e.append("\(label): id повторяется в файле") }
            seenGoals.insert(id)
            let stageDTOs = dto.stages ?? []
            if stageDTOs.isEmpty { e.append("\(label): нужен хотя бы один этап в stages") }
            var stages: [StageSnapshot] = []
            var openSeen = false
            for (j, sd) in stageDTOs.enumerated() {
                let st = (sd.title ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                if st.isEmpty { e.append("\(label): у этапа \(j + 1) нет title") }
                var closedAt: Date?
                if let raw = sd.closedAt {
                    if let d = parseDateTime(raw) { closedAt = d } else { e.append("\(label): этап \(j + 1): closedAt «\(raw)» — нужен ISO 8601 с часовым поясом") }
                }
                let closed = (sd.closed ?? false) || closedAt != nil
                if closed && openSeen { e.append("\(label): этап \(j + 1) закрыт после открытого — этапы закрываются по порядку") }
                if !closed { openSeen = true }
                var sid = UUID()
                if let raw = sd.id {
                    if let u = UUID(uuidString: raw) { sid = u } else { e.append("\(label): этап \(j + 1): id «\(raw)» — не UUID") }
                } else if let o = old, j < o.stages.count, o.stages[j].title == st {
                    sid = o.stages[j].id   // тот же этап на том же месте — сохраняем привязки задач
                }
                stages.append(StageSnapshot(id: sid, title: st, condition: sd.condition ?? "", closedAt: closed ? (closedAt ?? now) : nil))
            }
            var created: Date?
            if let raw = dto.createdAt {
                if let d = parseDateTime(raw) { created = d } else { e.append("\(label): createdAt «\(raw)» — нужен ISO 8601 с часовым поясом") }
            }
            var color = old?.color
            if let raw = dto.color {
                if let c = GoalColor(rawValue: raw) { color = c }
                else { e.append("\(label): color «\(raw)» — нужен один из: " + GoalColor.allCases.map(\.rawValue).joined(separator: ", ")) }
            }
            if !e.isEmpty { errors += e; continue }
            let g = GoalRules.normalized(GoalSnapshot(id: id, title: title, notes: dto.notes ?? old?.notes ?? "", stages: stages,
                                                      createdAt: created ?? old?.createdAt ?? orderStamp(now, i), completedAt: nil,
                                                      color: color), now: now)
            goalsOut.append(g)
            if old != nil { updatedGoals += 1 } else { newGoals += 1 }
        }
        // цели, на которые могут ссылаться задачи: из файла и (в merge) существующие
        var goalPool = goalsOut
        if mode == .merge {
            let fileIDs = Set(goalsOut.map(\.id))
            goalPool += existingGoals.filter { !fileIDs.contains($0.id) }
        }
        func findGoal(_ ref: String) -> [GoalSnapshot] {
            if let u = UUID(uuidString: ref) { return goalPool.filter { $0.id == u } }
            let key = ref.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            return goalPool.filter { $0.title.lowercased() == key }
        }

        let byID = Dictionary(existing.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        var seen = Set<UUID>()
        var result: [TaskSnapshot] = []
        var newCount = 0, updatedCount = 0

        for (i, dto) in fileTasks.enumerated() {
            let n = "Задача \(i + 1)"
            var e: [String] = []
            let title = (dto.title ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            if title.isEmpty { e.append("\(n): нет title") }
            let label = title.isEmpty ? n : "\(n) «\(title)»"

            var id = UUID()
            var old: TaskSnapshot?
            if let raw = dto.id {
                if let u = UUID(uuidString: raw) {
                    id = u
                    if mode == .merge { old = byID[u] }
                } else {
                    e.append("\(label): id «\(raw)» — не UUID")
                }
            }
            if seen.contains(id) { e.append("\(label): id повторяется в файле") }
            seen.insert(id)

            guard let statusRaw = dto.status, let status = TaskStatus(rawValue: statusRaw) else {
                e.append("\(label): status должен быть backlog, todo, doing или done")
                errors += e
                continue
            }

            func date(_ field: String, _ v: String?) -> Date? {
                guard let v else { return nil }
                if let d = parseDateTime(v) { return d }
                e.append("\(label): \(field) «\(v)» — нужен ISO 8601 с часовым поясом, например 2026-12-11T15:00:00+03:00")
                return nil
            }
            let start = date("startAt", dto.startAt)
            let due = date("dueAt", dto.dueAt)
            let taken = date("takenAt", dto.takenAt)
            let completed = date("completedAt", dto.completedAt)
            let created = date("createdAt", dto.createdAt)

            var soft: SoftPeriod?
            if let s = dto.soft {
                if status != .backlog { e.append("\(label): soft бывает только у backlog") }
                switch SoftKind(rawValue: s.kind) {
                case nil:
                    e.append("\(label): soft.kind должен быть week или month")
                case let kind?:
                    if let d = parseDay(s.start, cal) {
                        if kind == .week && RitmCalendar.weekdayIndex(d, cal) != 0 {
                            e.append("\(label): soft.start для week должен быть понедельником")
                        } else if kind == .month && cal.component(.day, from: d) != 1 {
                            e.append("\(label): soft.start для month должен быть 1-м числом")
                        } else {
                            soft = SoftPeriod(kind: kind, start: d)
                        }
                    } else {
                        e.append("\(label): soft.start «\(s.start)» — нужна дата вида 2026-12-14")
                    }
                }
            }

            if status == .todo || status == .doing {
                if dto.startAt == nil || dto.dueAt == nil {
                    e.append("\(label): для \(status.rawValue) нужны startAt и dueAt")
                } else if let start, let due, due <= start {
                    e.append("\(label): dueAt должен быть позже startAt")
                }
            }

            var goalID: UUID? = nil, stageID: UUID? = nil
            if let ref = dto.goal {
                let found = findGoal(ref)
                if found.isEmpty { e.append("\(label): цель «\(ref)» не найдена ни в файле, ни в приложении") }
                else if found.count > 1 { e.append("\(label): целей с названием «\(ref)» несколько — укажи id") }
                else {
                    goalID = found[0].id
                    if let n = dto.stage {
                        if n >= 1 && n <= found[0].stages.count { stageID = found[0].stages[n - 1].id }
                        else { e.append("\(label): в цели «\(found[0].title)» нет этапа \(n), их \(found[0].stages.count)") }
                    }
                }
            } else if dto.stage != nil {
                e.append("\(label): stage указан без goal")
            }

            var checklist = old?.checklist ?? []
            if let items = dto.checklist {
                checklist = []
                for (k, c) in items.enumerated() {
                    let text = (c.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                    if text.isEmpty { e.append("\(label): у пункта чек-листа \(k + 1) нет text") }
                    else { checklist.append(CheckItem(text: text, done: c.done ?? false)) }
                }
            }

            if !e.isEmpty { errors += e; continue }

            var t = TaskSnapshot(id: id, title: title, notes: dto.notes ?? old?.notes ?? "", status: status,
                                 startAt: status == .backlog ? nil : start,
                                 dueAt: status == .backlog ? nil : due,
                                 soft: soft,
                                 takenAt: status == .doing ? (taken ?? old?.takenAt ?? now) : (status == .done ? taken : nil),
                                 completedAt: status == .done ? (completed ?? old?.completedAt ?? now) : nil,
                                 createdAt: created ?? old?.createdAt ?? orderStamp(now, i),
                                 updatedAt: now,
                                 goalID: dto.goal == nil ? old?.goalID : goalID,
                                 stageID: dto.goal == nil ? old?.stageID : stageID,
                                 result: (dto.result ?? old?.result ?? "").trimmingCharacters(in: .whitespacesAndNewlines),
                                 checklist: checklist)
            if dto.notes == nil, let old { t.notes = old.notes }
            if old != nil { updatedCount += 1 } else { newCount += 1 }
            result.append(t)
        }

        // не больше одной задачи в работе после импорта
        let fileDoing = result.filter { $0.status == .doing }.map(\.id)
        var doingAfter = Set(fileDoing)
        if mode == .merge {
            let touched = Set(result.map(\.id))
            for t in existing where t.status == .doing && !touched.contains(t.id) { doingAfter.insert(t.id) }
        }
        if doingAfter.count > 1 {
            errors.append("После импорта в работе было бы \(doingAfter.count) задачи, а можно только одну")
        }

        if !errors.isEmpty { return .failure(ImportFailure(messages: errors)) }
        return .success(ImportPlan(mode: mode, goals: goalsOut, upserts: result, newCount: newCount, updatedCount: updatedCount,
                                   newGoals: newGoals, updatedGoals: updatedGoals))
    }

    // MARK: строгий контракт — неизвестные поля не игнорируем молча

    static let topKeys: Set<String> = ["schema", "mode", "goals", "tasks"]
    static let goalKeys: Set<String> = ["id", "title", "notes", "stages", "createdAt", "color"]
    static let stageKeys: Set<String> = ["id", "title", "condition", "closed", "closedAt"]
    static let taskKeys: Set<String> = ["id", "title", "notes", "status", "startAt", "dueAt", "soft",
                                        "takenAt", "completedAt", "createdAt", "goal", "stage", "result", "checklist"]
    static let softKeys: Set<String> = ["kind", "start"]
    static let checkKeys: Set<String> = ["text", "done"]

    /// Ошибки вида «Задача 2 «Почта»: неизвестное поле «notse» — может, notes?»
    static func unknownFieldErrors(_ data: Data) -> [String] {
        guard let top = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return [] }
        var out: [String] = []
        func check(_ obj: [String: Any], _ allowed: Set<String>, _ label: String) {
            for key in obj.keys.sorted() where !allowed.contains(key) {
                let hint = closest(key, in: allowed).map { " — может, \($0)?" } ?? ""
                out.append("\(label): неизвестное поле «\(key)»\(hint)")
            }
        }
        func named(_ base: String, _ obj: [String: Any]) -> String {
            let t = (obj["title"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            return t.isEmpty ? base : "\(base) «\(t)»"
        }
        check(top, topKeys, "Файл")
        for (i, g) in ((top["goals"] as? [Any]) ?? []).enumerated() {
            guard let g = g as? [String: Any] else { continue }
            let label = named("Цель \(i + 1)", g)
            check(g, goalKeys, label)
            for (j, st) in ((g["stages"] as? [Any]) ?? []).enumerated() {
                if let st = st as? [String: Any] { check(st, stageKeys, "\(label), этап \(j + 1)") }
            }
        }
        for (i, t) in ((top["tasks"] as? [Any]) ?? []).enumerated() {
            guard let t = t as? [String: Any] else { continue }
            let label = named("Задача \(i + 1)", t)
            check(t, taskKeys, label)
            if let soft = t["soft"] as? [String: Any] { check(soft, softKeys, "\(label), soft") }
            for (k, c) in ((t["checklist"] as? [Any]) ?? []).enumerated() {
                if let c = c as? [String: Any] { check(c, checkKeys, "\(label), чек-лист \(k + 1)") }
            }
        }
        return out
    }

    /// Ближайшее допустимое имя, если опечатка небольшая (≤ 2 правки)
    static func closest(_ key: String, in allowed: Set<String>) -> String? {
        let k = key.lowercased()
        var bestName: String?
        var bestDist = Int.max
        for name in allowed.sorted() {
            let d = distance(k, name.lowercased())
            if d < bestDist { bestDist = d; bestName = name }
        }
        return bestDist <= 2 ? bestName : nil
    }

    private static func distance(_ s1: String, _ s2: String) -> Int {
        let a: [Character] = Array(s1), b: [Character] = Array(s2)
        if a.isEmpty { return b.count }
        if b.isEmpty { return a.count }
        var prev: [Int] = Array(0...b.count)
        for i in 1...a.count {
            var cur: [Int] = Array(repeating: 0, count: b.count + 1)
            cur[0] = i
            for j in 1...b.count {
                let cost: Int = a[i - 1] == b[j - 1] ? 0 : 1
                let del: Int = prev[j] + 1
                let ins: Int = cur[j - 1] + 1
                let sub: Int = prev[j - 1] + cost
                cur[j] = Swift.min(del, Swift.min(ins, sub))
            }
            prev = cur
        }
        return prev[b.count]
    }

    /// Текст из буфера: Claude часто оборачивает JSON в ```json … ``` или пишет фразу до/после.
    /// Берём от первой «{» до последней «}».
    static func extractJSON(_ text: String) -> Data? {
        guard let a = text.firstIndex(of: "{"), let b = text.lastIndex(of: "}"), a < b else { return nil }
        return String(text[a...b]).data(using: .utf8)
    }

    /// Время создания для N-й записи файла: «сейчас» + N мс. Списки сортируются по нему,
    /// поэтому порядок задач в файле сохраняется (раньше у всех было одинаковое время — порядок терялся).
    static func orderStamp(_ now: Date, _ index: Int) -> Date {
        now.addingTimeInterval(Double(index) / 1000)
    }

    static func parseDateTime(_ s: String) -> Date? {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        if let d = f.date(from: s) { return d }
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f.date(from: s)
    }

    static func parseDay(_ s: String, _ cal: Calendar = RitmCalendar.calendar) -> Date? {
        let parts = s.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3, s.count == 10 else { return nil }
        var c = DateComponents()
        c.year = parts[0]; c.month = parts[1]; c.day = parts[2]
        guard let d = cal.date(from: c), cal.component(.day, from: d) == parts[2] else { return nil }
        return d
    }

    private static func describe(_ error: Error) -> String {
        switch error {
        case DecodingError.keyNotFound(let key, _): return "нет поля \(key.stringValue)"
        case DecodingError.typeMismatch(_, let ctx), DecodingError.valueNotFound(_, let ctx):
            return "неверный тип в " + ctx.codingPath.map(\.stringValue).joined(separator: ".")
        case DecodingError.dataCorrupted: return "файл повреждён или это не JSON"
        default: return error.localizedDescription
        }
    }
}

enum TaskExporter {
    static func export(_ tasks: [TaskSnapshot], goals: [GoalSnapshot] = [], timeZone: TimeZone = .current) throws -> Data {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        f.timeZone = timeZone
        var cal = RitmCalendar.calendar
        cal.timeZone = timeZone
        func s(_ d: Date?) -> String? { d.map { f.string(from: $0) } }
        func day(_ d: Date) -> String {
            let c = cal.dateComponents([.year, .month, .day], from: d)
            return String(format: "%04d-%02d-%02d", c.year!, c.month!, c.day!)
        }
        let byGoal = Dictionary(goals.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let dtos = tasks.sorted { $0.createdAt < $1.createdAt }.map { t -> TaskDTO in
            let g = t.goalID.flatMap { byGoal[$0] }
            return TaskDTO(id: t.id.uuidString, title: t.title, notes: t.notes.isEmpty ? nil : t.notes,
                           status: t.status.rawValue, startAt: s(t.startAt), dueAt: s(t.dueAt),
                           soft: t.soft.map { SoftDTO(kind: $0.kind.rawValue, start: day($0.start)) },
                           takenAt: s(t.takenAt), completedAt: s(t.completedAt), createdAt: s(t.createdAt),
                           goal: g?.id.uuidString, stage: g.flatMap { g in t.stageID.flatMap { g.number(of: $0) } },
                           result: t.result.isEmpty ? nil : t.result,
                           checklist: t.checklist.isEmpty ? nil : t.checklist.map { CheckDTO(text: $0.text, done: $0.done ? true : nil) })
        }
        let goalDTOs = goals.sorted { $0.createdAt < $1.createdAt }.map { g in
            GoalDTO(id: g.id.uuidString, title: g.title, notes: g.notes.isEmpty ? nil : g.notes,
                    stages: g.stages.map { StageDTO(id: $0.id.uuidString, title: $0.title,
                                                    condition: $0.condition.isEmpty ? nil : $0.condition,
                                                    closed: $0.isClosed ? true : nil, closedAt: s($0.closedAt)) },
                    createdAt: s(g.createdAt), color: g.color?.rawValue)
        }
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return try enc.encode(TaskFile(schema: TaskImporter.currentSchema, mode: nil,
                                       goals: goalDTOs.isEmpty ? nil : goalDTOs, tasks: dtos))
    }
}

/// Текст инструкции, который копирует кнопка в «Ещё» — чтобы попросить Claude составить JSON.
enum ImportInstruction {
    static func text(now: Date = .now, _ cal: Calendar = RitmCalendar.calendar) -> String {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        f.timeZone = cal.timeZone
        return """
        Сделай JSON для импорта в мой таск-трекер «Ритм».
        Сейчас: \(f.string(from: now)).
        Формат: {"schema":3,"mode":"merge","goals":[...],"tasks":[...]}.
        Поля задачи:
        - title — название (обязательно)
        - notes — описание (необязательно; можно Markdown: **жирный**, *курсив*, списки «- », ссылки)
        - status — backlog | todo | doing | done
        - startAt и dueAt — ISO 8601 с часовым поясом (+03:00), обязательны для todo и doing, dueAt позже startAt
        - soft — {"kind":"week"|"month","start":"ГГГГ-ММ-ДД"} — только для backlog: примерный период без точного времени; start — понедельник недели или 1-е число месяца
        - goal — название или id цели (из goals этого файла или уже существующей), stage — номер этапа с 1; без цели — не указывай
        - checklist — пункты внутри задачи: [{"text":"…"}], отмеченный — "done": true (необязательно)
        - result — итог выполненной задачи (необязательно, обычно не нужен)
        Цели (goals, если просят):
        - title, notes, stages — этапы по порядку от старта к концу: {"title":"…","condition":"условие закрытия этапа"}
        - color — violet | teal | pink | yellow | green | indigo (необязательно, без него цвет подберётся сам)
        - закрытые этапы — "closed": true, только подряд с первого
        Правила: только перечисленные поля — лишние или с опечаткой импорт не примет. id не придумывай. Нет времени — ставь backlog; есть примерный период («на следующей неделе», «в январе») — добавь soft. doing — не больше одной задачи.
        Верни только JSON, без пояснений.
        Список задач:
        """
    }
}
