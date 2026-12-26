import Foundation

/// Тихие часы: в этот промежуток пинков нет. По умолчанию 00:00–08:00 по Москве.
struct QuietHours: Equatable, Sendable {
    var startHour: Int = 0
    var endHour: Int = 8
    var timeZone: TimeZone = RitmCalendar.moscow

    private var cal: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = timeZone
        return c
    }

    func isQuiet(_ date: Date) -> Bool {
        let h = cal.component(.hour, from: date)
        if startHour <= endHour { return h >= startHour && h < endHour }
        return h >= startHour || h < endHour       // промежуток через полночь, например 23–7
    }

    /// Ближайший момент не раньше `date`, когда пинать уже можно
    func nextAllowed(after date: Date) -> Date {
        guard isQuiet(date) else { return date }
        let c = cal
        var end = c.date(bySettingHour: endHour, minute: 0, second: 0, of: date)!
        if end <= date { end = c.date(byAdding: .day, value: 1, to: end)! }
        return end
    }
}

enum NagKind: String, Equatable, Sendable {
    /// «К выполнению», наступило «начать к»
    case start
    /// «В работе», наступило плановое «закончить к» — один раз, с кнопками «Готово» / «Не готово»
    case due
}

/// Один запланированный пинок
struct Nag: Equatable, Sendable {
    let fireDate: Date
    let taskID: UUID
    let kind: NagKind
    let title: String
    /// Сколько ещё задач горит в эту минуту
    let othersCount: Int
    /// В работе есть другая задача — кнопка «В работе» должна открыть приложение и спросить
    let takeNeedsApp: Bool
    /// Последний пинок в очереди, а пинать ещё есть что: просим открыть приложение
    let isLastInQueue: Bool
    /// К какому времени относится пинок (start или due) — для текста
    let referenceDate: Date
    /// Для пинка по концу: когда задачу взяли — чтобы написать «идёт 50 мин»
    var startedAt: Date? = nil
}

/// Раскладывает пинки на ближайшее время.
/// По старту — каждую минуту, пока задачу не возьмут: iOS держит не больше 64 уведомлений,
/// поэтому берём `capacity` ближайших минут, в каждую — одно уведомление про самую раннюю задачу.
/// По концу задачи в работе — один пинок в плановое «закончить к» (сверх `capacity`).
struct NagPlanner: Sendable {
    var quiet = QuietHours()
    var capacity = 60
    /// Дальше этого горизонта не смотрим (защита от бесконечного цикла)
    var horizon: TimeInterval = 60 * 24 * 3600

    func plan(tasks: [TaskSnapshot], now: Date) -> [Nag] {
        let active = tasks.filter { $0.status == .todo || $0.status == .doing }
        guard !active.isEmpty, capacity > 0 else { return [] }
        let doing = active.first { $0.status == .doing }
        let doingID = doing?.id
        let limit = now.addingTimeInterval(horizon)

        var result: [Nag] = []
        var dueNag: Nag? = nil
        if let doing, let due = doing.dueAt {
            let fire = Self.ceilMinute(quiet.nextAllowed(after: due))
            if fire > now && fire <= limit {
                dueNag = Nag(fireDate: fire, taskID: doing.id, kind: .due, title: doing.title, othersCount: 0,
                             takeNeedsApp: false, isLastInQueue: false, referenceDate: due,
                             startedAt: doing.takenAt ?? doing.startAt)
            }
        }
        // первая минута — следующая целая минута после «сейчас»
        var t = Self.ceilMinute(now.addingTimeInterval(1))
        var truncated = false

        while t <= limit {
            if quiet.isQuiet(t) {
                t = Self.ceilMinute(quiet.nextAllowed(after: t))
                continue
            }
            let burning = Self.burning(active, at: t)
            guard let top = burning.first else {
                // ничего не горит — прыгаем к следующему событию
                guard let next = Self.nextEvent(active, after: t) else { break }
                t = Self.ceilMinute(next)
                continue
            }
            if result.count == capacity { truncated = true; break }
            let ref = top.startAt ?? t
            result.append(Nag(fireDate: t, taskID: top.id, kind: .start,
                              title: top.title, othersCount: burning.count - 1,
                              takeNeedsApp: top.status == .todo && doingID != nil && doingID != top.id,
                              isLastInQueue: false, referenceDate: ref))
            t = t.addingTimeInterval(60)
        }

        if truncated, let last = result.popLast() {
            result.append(Nag(fireDate: last.fireDate, taskID: last.taskID, kind: last.kind, title: last.title,
                              othersCount: last.othersCount, takeNeedsApp: last.takeNeedsApp,
                              isLastInQueue: true, referenceDate: last.referenceDate))
        }
        if let dueNag { result.append(dueNag) }
        return result.sorted { $0.fireDate < $1.fireDate }
    }

    /// Задачи «к выполнению», у которых наступило «начать к», самая ранняя первой
    static func burning(_ tasks: [TaskSnapshot], at t: Date) -> [TaskSnapshot] {
        tasks.filter { $0.isStartBurning(now: t) }
            .sorted { ($0.startAt!, $0.createdAt, $0.id.uuidString) < ($1.startAt!, $1.createdAt, $1.id.uuidString) }
    }

    static func nextEvent(_ tasks: [TaskSnapshot], after t: Date) -> Date? {
        tasks.compactMap { task -> Date? in
            switch task.status {
            case .todo: return task.startAt.flatMap { $0 > t ? $0 : nil }
            default: return nil
            }
        }.min()
    }

    static func ceilMinute(_ d: Date) -> Date {
        Date(timeIntervalSince1970: (d.timeIntervalSince1970 / 60).rounded(.up) * 60)
    }
}

/// Тексты уведомлений
enum NagText {
    static func title(_ nag: Nag) -> String {
        switch nag.kind {
        case .start: return "Пора начинать"
        case .due: return "Время вышло"
        }
    }

    /// «Kafka — старт в 15:00, прошло 3 мин» / «Почта — по плану до 14:40, идёт 50 мин»
    static func body(_ nag: Nag, _ cal: Calendar = RitmCalendar.calendar) -> String {
        let at = RitmCalendar.hm(nag.referenceDate, cal)
        let late = max(0, Int(nag.fireDate.timeIntervalSince(nag.referenceDate) / 60))
        var s = nag.title + " — "
        switch nag.kind {
        case .start:
            s += "старт в " + at
            if late > 0 { s += ", прошло \(minutesText(late))" }
        case .due:
            s += "по плану до " + at
            if let started = nag.startedAt {
                let going = max(0, Int(nag.fireDate.timeIntervalSince(started) / 60))
                s += ", идёт \(minutesText(going))"
            }
        }
        if nag.othersCount > 0 { s += " · ещё горят: \(nag.othersCount)" }
        if nag.isLastInQueue { s += "\nОткрой «Ритм», иначе напоминания остановятся" }
        return s
    }

    static func minutesText(_ m: Int) -> String {
        if m < 60 { return "\(m) мин" }
        let h = m / 60, r = m % 60
        return r == 0 ? "\(h) ч" : "\(h) ч \(r) мин"
    }
}
