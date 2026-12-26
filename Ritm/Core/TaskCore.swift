import Foundation

// Чистая логика задач: без SwiftData и UIKit, чтобы её можно было гонять юнит-тестами.

enum TaskStatus: String, Codable, CaseIterable, Sendable {
    case backlog, todo, doing, done

    var title: String {
        switch self {
        case .backlog: return "Бэклог"
        case .todo: return "К выполнению"
        case .doing: return "В работе"
        case .done: return "Готово"
        }
    }
}

enum SoftKind: String, Codable, Sendable {
    case week, month
}

/// Мягкий период бэклога. Хранится абсолютной датой: начало недели (понедельник) или 1-е число месяца.
struct SoftPeriod: Equatable, Hashable, Sendable {
    var kind: SoftKind
    var start: Date

    /// Конец периода (не включительно)
    func end(_ cal: Calendar = RitmCalendar.calendar) -> Date {
        switch kind {
        case .week: return cal.date(byAdding: .day, value: 7, to: start)!
        case .month: return cal.date(byAdding: .month, value: 1, to: start)!
        }
    }

    func contains(_ date: Date, _ cal: Calendar = RitmCalendar.calendar) -> Bool {
        date >= start && date < end(cal)
    }

    static func week(containing date: Date, _ cal: Calendar = RitmCalendar.calendar) -> SoftPeriod {
        SoftPeriod(kind: .week, start: RitmCalendar.startOfWeek(date, cal))
    }

    static func month(containing date: Date, _ cal: Calendar = RitmCalendar.calendar) -> SoftPeriod {
        SoftPeriod(kind: .month, start: RitmCalendar.startOfMonth(date, cal))
    }

    /// Подпись относительно «сейчас»: «эта неделя», «след. неделя», «декабрь»…
    func label(now: Date = .now, _ cal: Calendar = RitmCalendar.calendar) -> String {
        switch kind {
        case .week:
            let thisWeek = RitmCalendar.startOfWeek(now, cal)
            let diff = cal.dateComponents([.day], from: thisWeek, to: start).day ?? 0
            switch diff {
            case 0: return "эта неделя"
            case 7: return "след. неделя"
            case ..<0: return "прошлая неделя"
            default:
                return "неделя с " + RitmCalendar.dayMonth(start, cal)
            }
        case .month:
            let name = RitmCalendar.monthName(start, cal)
            let thisYear = cal.component(.year, from: now)
            let y = cal.component(.year, from: start)
            return y == thisYear ? name : "\(name) \(y)"
        }
    }

    /// Период уже закончился
    func isPast(now: Date = .now, _ cal: Calendar = RitmCalendar.calendar) -> Bool { end(cal) <= now }
}

/// Пункт чек-листа задачи
struct CheckItem: Codable, Equatable, Identifiable, Sendable {
    var id: UUID
    var text: String
    var done: Bool

    init(id: UUID = UUID(), text: String, done: Bool = false) {
        self.id = id
        self.text = text
        self.done = done
    }
}

/// Снимок задачи — значение, с которым работают правила, планировщик пинков и импорт.
struct TaskSnapshot: Equatable, Identifiable, Sendable {
    var id: UUID
    var title: String
    var notes: String
    var status: TaskStatus
    var startAt: Date?
    var dueAt: Date?
    var soft: SoftPeriod?
    var takenAt: Date?
    var completedAt: Date?
    var createdAt: Date
    var updatedAt: Date
    /// Цель и этап, к которым привязана задача (nil — обычная задача)
    var goalID: UUID?
    var stageID: UUID?
    /// Итог — что получилось, пишется после «Готово» (необязательно)
    var result: String
    /// Чек-лист — пункты внутри задачи
    var checklist: [CheckItem]

    init(id: UUID = UUID(), title: String, notes: String = "", status: TaskStatus,
         startAt: Date? = nil, dueAt: Date? = nil, soft: SoftPeriod? = nil,
         takenAt: Date? = nil, completedAt: Date? = nil, createdAt: Date = .now, updatedAt: Date? = nil,
         goalID: UUID? = nil, stageID: UUID? = nil, result: String = "", checklist: [CheckItem] = []) {
        self.id = id
        self.title = title
        self.notes = notes
        self.status = status
        self.startAt = startAt
        self.dueAt = dueAt
        self.soft = soft
        self.takenAt = takenAt
        self.completedAt = completedAt
        self.createdAt = createdAt
        self.updatedAt = updatedAt ?? createdAt
        self.goalID = goalID
        self.stageID = stageID
        self.result = result
        self.checklist = checklist
    }

    /// Сколько пунктов чек-листа отмечено
    var checkedCount: Int { checklist.filter(\.done).count }

    /// Готово больше суток назад — скрыта из интерфейса, но лежит в базе и попадает в экспорт
    func isArchived(now: Date = .now) -> Bool {
        guard status == .done, let completedAt else { return false }
        return now.timeIntervalSince(completedAt) >= TaskRules.archiveAfter
    }

    /// Задача «К выполнению», у которой уже наступило время начала
    func isStartBurning(now: Date = .now) -> Bool {
        status == .todo && (startAt.map { $0 <= now } ?? false)
    }

    /// Задача в работе, у которой вышло время
    func isOverdue(now: Date = .now) -> Bool {
        status == .doing && (dueAt.map { $0 <= now } ?? false)
    }

    var duration: TimeInterval? {
        guard let startAt, let dueAt else { return nil }
        return dueAt.timeIntervalSince(startAt)
    }
}

/// Стабильный порядок: при равенстве главного ключа — по времени создания, затем по id.
/// Без этого задачи с одинаковым временем начала или статусом прыгали местами.
/// Русское склонение по числу: plural(5, "задача", "задачи", "задач") → «задач»
func plural(_ n: Int, _ one: String, _ few: String, _ many: String) -> String {
    let n10 = n % 10, n100 = n % 100
    if n10 == 1 && n100 != 11 { return one }
    if (2...4).contains(n10) && !(12...14).contains(n100) { return few }
    return many
}

/// Что показывает экран «Сейчас»: только сегодняшний день, будущее живёт в «Плане»
enum NowScope {
    /// Конец сегодняшнего календарного дня (полночь)
    static func endOfToday(_ now: Date, _ cal: Calendar = RitmCalendar.calendar) -> Date {
        cal.date(byAdding: .day, value: 1, to: cal.startOfDay(for: now))!
    }

    /// «К выполнению» с началом до конца сегодняшнего дня. Просрочка с прошлых дней попадает сама.
    static func today(_ tasks: [TaskSnapshot], now: Date, _ cal: Calendar = RitmCalendar.calendar) -> [TaskSnapshot] {
        let end = endOfToday(now, cal)
        return tasks.filter { $0.status == .todo && ($0.startAt.map { $0 < end } ?? false) }
            .sorted(by: TaskOrder.byStart)
    }

    /// Ближайшая задача «К выполнению» вообще, в том числе в будущих днях
    static func upcoming(_ tasks: [TaskSnapshot]) -> TaskSnapshot? {
        tasks.filter { $0.status == .todo && $0.startAt != nil }.sorted(by: TaskOrder.byStart).first
    }
}

enum TaskOrder {
    static func byStart(_ a: TaskSnapshot, _ b: TaskSnapshot) -> Bool {
        let sa = a.startAt ?? .distantFuture, sb = b.startAt ?? .distantFuture
        if sa != sb { return sa < sb }
        return byCreation(a, b)
    }

    static func byCreation(_ a: TaskSnapshot, _ b: TaskSnapshot) -> Bool {
        if a.createdAt != b.createdAt { return a.createdAt < b.createdAt }
        return a.id.uuidString < b.id.uuidString
    }
}

enum RuleError: Error, Equatable, LocalizedError {
    case emptyTitle
    case timesRequired
    case dueNotAfterStart
    case softOnlyForBacklog
    case anotherInProgress(UUID)
    case wrongStatus(TaskStatus)

    var errorDescription: String? {
        switch self {
        case .emptyTitle: return "Нужно название"
        case .timesRequired: return "Нужны оба времени: «начать к» и «закончить к»"
        case .dueNotAfterStart: return "«Закончить к» должно быть позже «начать к»"
        case .softOnlyForBacklog: return "Примерный период бывает только у бэклога"
        case .anotherInProgress: return "В работе уже есть задача"
        case .wrongStatus(let s): return "Нельзя из статуса «\(s.title)»"
        }
    }
}

/// Правила переходов между статусами. Все функции чистые: на вход снимок, на выход новый снимок.
enum TaskRules {
    static let archiveAfter: TimeInterval = 24 * 3600
    static let defaultDuration: TimeInterval = 3600

    static func validate(_ t: TaskSnapshot) throws {
        if t.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { throw RuleError.emptyTitle }
        switch t.status {
        case .todo, .doing:
            guard let s = t.startAt, let d = t.dueAt else { throw RuleError.timesRequired }
            if d <= s { throw RuleError.dueNotAfterStart }
            if t.soft != nil { throw RuleError.softOnlyForBacklog }
        case .backlog:
            break
        case .done:
            if t.soft != nil { throw RuleError.softOnlyForBacklog }
        }
    }

    /// Задача в работе, кроме указанной
    static func inProgress(_ all: [TaskSnapshot], except id: UUID? = nil) -> TaskSnapshot? {
        all.first { $0.status == .doing && $0.id != id }
    }

    /// Бэклог/Готово → К выполнению с точным временем
    static func schedule(_ t: TaskSnapshot, start: Date, due: Date, now: Date = .now) throws -> TaskSnapshot {
        guard t.status != .doing else { throw RuleError.wrongStatus(t.status) }
        var n = t
        n.status = .todo
        n.startAt = start
        n.dueAt = due
        n.soft = nil
        n.takenAt = nil
        n.completedAt = nil
        n.updatedAt = now
        try validate(n)
        return n
    }

    /// В бэклог: время стирается, можно указать примерный период
    static func toBacklog(_ t: TaskSnapshot, soft: SoftPeriod? = nil, now: Date = .now) -> TaskSnapshot {
        var n = t
        n.status = .backlog
        n.startAt = nil
        n.dueAt = nil
        n.soft = soft
        n.takenAt = nil
        n.completedAt = nil
        n.updatedAt = now
        return n
    }

    /// К выполнению → В работе. Если в работе уже другая задача — ошибка: сначала решить её судьбу.
    static func take(_ t: TaskSnapshot, all: [TaskSnapshot], now: Date = .now) throws -> TaskSnapshot {
        guard t.status == .todo else { throw RuleError.wrongStatus(t.status) }
        if let other = inProgress(all, except: t.id) { throw RuleError.anotherInProgress(other.id) }
        var n = t
        n.status = .doing
        n.takenAt = now
        n.updatedAt = now
        // тайминги под факт: старт = когда взял (раньше или позже плана), конец не трогаем.
        // Взял уже после планового конца — конец сдвигается, плановая длительность сохраняется.
        let duration = max(t.duration ?? defaultDuration, 60)
        n.startAt = now
        if let due = t.dueAt, due > now {
            n.dueAt = due
        } else {
            n.dueAt = now.addingTimeInterval(duration)
        }
        return n
    }

    /// → Готово
    static func complete(_ t: TaskSnapshot, now: Date = .now) throws -> TaskSnapshot {
        guard t.status == .doing || t.status == .todo else { throw RuleError.wrongStatus(t.status) }
        var n = t
        n.status = .done
        n.completedAt = now
        n.updatedAt = now
        // конец = когда нажал «Готово». Старт не трогаем, если только закрыл раньше планового старта
        n.dueAt = now
        if let s = n.startAt, s > now { n.startAt = now }
        if n.startAt == nil { n.startAt = t.takenAt ?? now }
        return n
    }

    /// В работе → К выполнению с новым временем начала. Длительность сохраняется.
    static func returnToTodo(_ t: TaskSnapshot, newStart: Date, now: Date = .now) throws -> TaskSnapshot {
        guard t.status == .doing else { throw RuleError.wrongStatus(t.status) }
        var n = t
        n.status = .todo
        n.startAt = newStart
        n.dueAt = newStart.addingTimeInterval(max(t.duration ?? defaultDuration, 60))
        n.takenAt = nil
        n.updatedAt = now
        return n
    }

    /// «+15 минут» / «+1 час» = «отстань на столько». До работы двигаются оба времени, в работе — только дедлайн.
    static func snooze(_ t: TaskSnapshot, by delta: TimeInterval, now: Date = .now) throws -> TaskSnapshot {
        var n = t
        switch t.status {
        case .todo:
            guard let s = t.startAt else { throw RuleError.timesRequired }
            let duration = t.duration ?? defaultDuration
            let newStart = max(s, now).addingTimeInterval(delta)
            n.startAt = newStart
            n.dueAt = newStart.addingTimeInterval(duration)
        case .doing:
            guard let d = t.dueAt else { throw RuleError.timesRequired }
            n.dueAt = max(d, now).addingTimeInterval(delta)
        default:
            throw RuleError.wrongStatus(t.status)
        }
        n.updatedAt = now
        return n
    }

    /// Время по умолчанию для новой задачи: начало следующего часа, длительность час
    static func defaultTimes(now: Date = .now, _ cal: Calendar = RitmCalendar.calendar) -> (Date, Date) {
        let hourStart = cal.dateInterval(of: .hour, for: now)!.start
        let start = cal.date(byAdding: .hour, value: 1, to: hourStart)!
        return (start, start.addingTimeInterval(defaultDuration))
    }
}

/// Календарь приложения: неделя с понедельника, русские названия.
enum RitmCalendar {
    static var calendar: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.locale = Locale(identifier: "ru_RU")
        c.firstWeekday = 2
        c.minimumDaysInFirstWeek = 4
        c.timeZone = .current
        return c
    }

    static let moscow = TimeZone(identifier: "Europe/Moscow")!

    static func startOfWeek(_ date: Date, _ cal: Calendar = calendar) -> Date {
        cal.dateInterval(of: .weekOfYear, for: date)!.start
    }

    static func startOfMonth(_ date: Date, _ cal: Calendar = calendar) -> Date {
        cal.dateInterval(of: .month, for: date)!.start
    }

    static let monthNames = ["январь", "февраль", "март", "апрель", "май", "июнь",
                             "июль", "август", "сентябрь", "октябрь", "ноябрь", "декабрь"]
    static let monthGenitive = ["января", "февраля", "марта", "апреля", "мая", "июня",
                                "июля", "августа", "сентября", "октября", "ноября", "декабря"]
    static let weekdayShort = ["Пн", "Вт", "Ср", "Чт", "Пт", "Сб", "Вс"]

    static func monthName(_ date: Date, _ cal: Calendar = calendar) -> String {
        monthNames[cal.component(.month, from: date) - 1]
    }

    static func dayMonth(_ date: Date, _ cal: Calendar = calendar) -> String {
        "\(cal.component(.day, from: date)) " + monthGenitive[cal.component(.month, from: date) - 1]
    }

    /// 0 = понедельник … 6 = воскресенье
    static func weekdayIndex(_ date: Date, _ cal: Calendar = calendar) -> Int {
        (cal.component(.weekday, from: date) + 5) % 7
    }

    /// «Сегодня, сб 26», «Завтра, вс 27», «Пн 28 декабря»
    static func dayTitle(_ day: Date, now: Date = .now, _ cal: Calendar = calendar) -> String {
        let wd = weekdayShort[weekdayIndex(day, cal)].lowercased()
        let base = "\(wd) \(cal.component(.day, from: day))"
        if cal.isDate(day, inSameDayAs: now) { return "Сегодня, " + base }
        if let tomorrow = cal.date(byAdding: .day, value: 1, to: now), cal.isDate(day, inSameDayAs: tomorrow) {
            return "Завтра, " + base
        }
        return base.prefix(1).uppercased() + base.dropFirst() + " " + monthGenitive[cal.component(.month, from: day) - 1]
    }

    static func hm(_ date: Date, _ cal: Calendar = calendar) -> String {
        let c = cal.dateComponents([.hour, .minute], from: date)
        return String(format: "%02d:%02d", c.hour ?? 0, c.minute ?? 0)
    }

    /// «15:00», «завтра 10:00», «пт 12 дек 10:00»
    static func relative(_ date: Date, now: Date = .now, _ cal: Calendar = calendar) -> String {
        if cal.isDate(date, inSameDayAs: now) { return hm(date, cal) }
        if let tomorrow = cal.date(byAdding: .day, value: 1, to: now), cal.isDate(date, inSameDayAs: tomorrow) {
            return "завтра " + hm(date, cal)
        }
        if let yesterday = cal.date(byAdding: .day, value: -1, to: now), cal.isDate(date, inSameDayAs: yesterday) {
            return "вчера " + hm(date, cal)
        }
        return weekdayShort[weekdayIndex(date, cal)].lowercased() + " " + dayMonth(date, cal) + " " + hm(date, cal)
    }
}
