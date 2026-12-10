import Foundation

/// Формат файла импорта/экспорта. Описание для людей и Claude — docs/import-format.md
struct TaskFile: Codable {
    var schema: Int
    var mode: String?
    var tasks: [TaskDTO]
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
    /// Новые и обновлённые задачи (обновлённые — с тем же id)
    var upserts: [TaskSnapshot]
    var newCount: Int
    var updatedCount: Int
}

struct ImportFailure: Error, Equatable, LocalizedError {
    var messages: [String]
    var errorDescription: String? { messages.joined(separator: "\n") }
}

enum TaskImporter {
    static let currentSchema = 1

    static func plan(_ data: Data, existing: [TaskSnapshot], now: Date = .now,
                     _ cal: Calendar = RitmCalendar.calendar) -> Result<ImportPlan, ImportFailure> {
        let file: TaskFile
        do {
            file = try JSONDecoder().decode(TaskFile.self, from: data)
        } catch {
            return .failure(ImportFailure(messages: ["Файл не похож на JSON трекера: \(describe(error))"]))
        }
        var errors: [String] = []
        if file.schema != currentSchema {
            errors.append("Версия схемы \(file.schema) не поддерживается, нужна \(currentSchema)")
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
        if file.tasks.isEmpty { errors.append("В файле нет задач") }

        let byID = Dictionary(existing.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        var seen = Set<UUID>()
        var result: [TaskSnapshot] = []
        var newCount = 0, updatedCount = 0

        for (i, dto) in file.tasks.enumerated() {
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

            if !e.isEmpty { errors += e; continue }

            var t = TaskSnapshot(id: id, title: title, notes: dto.notes ?? old?.notes ?? "", status: status,
                                 startAt: status == .backlog ? nil : start,
                                 dueAt: status == .backlog ? nil : due,
                                 soft: soft,
                                 takenAt: status == .doing ? (taken ?? old?.takenAt ?? now) : (status == .done ? taken : nil),
                                 completedAt: status == .done ? (completed ?? old?.completedAt ?? now) : nil,
                                 createdAt: created ?? old?.createdAt ?? now,
                                 updatedAt: now)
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
        return .success(ImportPlan(mode: mode, upserts: result, newCount: newCount, updatedCount: updatedCount))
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
    static func export(_ tasks: [TaskSnapshot], timeZone: TimeZone = .current) throws -> Data {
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
        let dtos = tasks.sorted { $0.createdAt < $1.createdAt }.map { t in
            TaskDTO(id: t.id.uuidString, title: t.title, notes: t.notes.isEmpty ? nil : t.notes,
                    status: t.status.rawValue, startAt: s(t.startAt), dueAt: s(t.dueAt),
                    soft: t.soft.map { SoftDTO(kind: $0.kind.rawValue, start: day($0.start)) },
                    takenAt: s(t.takenAt), completedAt: s(t.completedAt), createdAt: s(t.createdAt))
        }
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return try enc.encode(TaskFile(schema: TaskImporter.currentSchema, mode: nil, tasks: dtos))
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
        Формат: {"schema":1,"mode":"merge","tasks":[...]}.
        Поля задачи:
        - title — название (обязательно)
        - notes — описание (необязательно)
        - status — backlog | todo | doing | done
        - startAt и dueAt — ISO 8601 с часовым поясом (+03:00), обязательны для todo и doing, dueAt позже startAt
        - soft — {"kind":"week"|"month","start":"ГГГГ-ММ-ДД"} — только для backlog: примерный период без точного времени; start — понедельник недели или 1-е число месяца
        Правила: id не придумывай. Нет времени — ставь backlog; есть примерный период («на следующей неделе», «в январе») — добавь soft. doing — не больше одной задачи.
        Верни только JSON, без пояснений.
        Список задач:
        """
    }
}
