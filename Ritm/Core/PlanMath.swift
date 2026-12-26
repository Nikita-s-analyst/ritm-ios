import Foundation

/// Расчёты для вкладки «План»: дни недели, сетка месяца, счётчики задач.
enum PlanMath {
    static func weekDays(_ weekStart: Date, _ cal: Calendar = RitmCalendar.calendar) -> [Date] {
        (0..<7).map { cal.date(byAdding: .day, value: $0, to: weekStart)! }
    }

    /// Сетка месяца по неделям с понедельника: nil — пустая клетка
    static func monthGrid(_ monthStart: Date, _ cal: Calendar = RitmCalendar.calendar) -> [Date?] {
        let days = cal.range(of: .day, in: .month, for: monthStart)!.count
        let lead = RitmCalendar.weekdayIndex(monthStart, cal)
        var cells: [Date?] = Array(repeating: nil, count: lead)
        for d in 0..<days { cells.append(cal.date(byAdding: .day, value: d, to: monthStart)!) }
        while cells.count % 7 != 0 { cells.append(nil) }
        return cells
    }

    /// Задачи со временем начала в этот день (бэклог не считается), по времени
    static func tasks(on day: Date, _ tasks: [TaskSnapshot], _ cal: Calendar = RitmCalendar.calendar) -> [TaskSnapshot] {
        tasks.filter { t in
            guard t.status != .backlog, let s = t.startAt else { return false }
            return cal.isDate(s, inSameDayAs: day)
        }
        .sorted(by: TaskOrder.byStart)
    }

    static func count(on day: Date, _ tasks: [TaskSnapshot], _ cal: Calendar = RitmCalendar.calendar) -> Int {
        self.tasks(on: day, tasks, cal).count
    }

    /// Бэклог «без времени на этой неделе»
    static func softForWeek(_ weekStart: Date, _ tasks: [TaskSnapshot], _ cal: Calendar = RitmCalendar.calendar) -> [TaskSnapshot] {
        tasks.filter { $0.status == .backlog && $0.soft?.kind == .week && cal.isDate($0.soft!.start, inSameDayAs: weekStart) }
    }

    /// Бэклог «без времени в этом месяце»: период-месяц и недели, начинающиеся в этом месяце
    static func softForMonth(_ monthStart: Date, _ tasks: [TaskSnapshot], _ cal: Calendar = RitmCalendar.calendar) -> [TaskSnapshot] {
        let month = SoftPeriod(kind: .month, start: monthStart)
        return tasks.filter { t in
            guard t.status == .backlog, let soft = t.soft else { return false }
            switch soft.kind {
            case .month: return cal.isDate(soft.start, inSameDayAs: monthStart)
            case .week: return month.contains(soft.start, cal)
            }
        }
        .sorted { $0.soft!.start < $1.soft!.start }
    }

    /// «7–13 декабря», «29 декабря – 4 января»
    static func weekTitle(_ weekStart: Date, _ cal: Calendar = RitmCalendar.calendar) -> String {
        let end = cal.date(byAdding: .day, value: 6, to: weekStart)!
        let m1 = cal.component(.month, from: weekStart), m2 = cal.component(.month, from: end)
        let d1 = cal.component(.day, from: weekStart), d2 = cal.component(.day, from: end)
        if m1 == m2 { return "\(d1)–\(d2) " + RitmCalendar.monthGenitive[m2 - 1] }
        return RitmCalendar.dayMonth(weekStart, cal) + " – " + RitmCalendar.dayMonth(end, cal)
    }

    static func monthTitle(_ monthStart: Date, _ cal: Calendar = RitmCalendar.calendar) -> String {
        let name = RitmCalendar.monthName(monthStart, cal)
        return name.prefix(1).uppercased() + name.dropFirst() + " \(cal.component(.year, from: monthStart))"
    }
}

/// Загрузка дня и раскладка шкалы времени
enum DayLoad {
    /// Сколько времени занято задачами, которые начинаются в этот день (включая выполненные)
    static func busy(on day: Date, _ tasks: [TaskSnapshot], _ cal: Calendar = RitmCalendar.calendar) -> TimeInterval {
        PlanMath.tasks(on: day, tasks, cal).reduce(0) { $0 + max(0, $1.duration ?? 0) }
    }

    /// Плотно — от 6 часов
    static let denseFrom: TimeInterval = 6 * 3600

    /// «свободно», «легко», «нормально», «плотно»
    static func label(_ busy: TimeInterval) -> String {
        switch busy {
        case ..<60: "свободно"
        case ..<(3 * 3600): "легко"
        case ..<denseFrom: "нормально"
        default: "плотно"
        }
    }

    /// Доля полоски под днём недели: 9 часов — полная
    static func fraction(_ busy: TimeInterval) -> Double { min(1, busy / (9 * 3600)) }

    /// Насыщенность клетки тепловой карты месяца: 0 — пусто, 8 часов и больше — максимум
    static func heat(_ busy: TimeInterval) -> Double {
        guard busy >= 60 else { return 0 }
        return 0.14 + min(busy, 8 * 3600) / (8 * 3600) * 0.56
    }

    /// «6 ч 15 мин», «45 мин», «2 ч»
    static func text(_ t: TimeInterval) -> String { NagText.minutesText(Int((t / 60).rounded())) }

    /// Короткая подпись для клетки месяца: «1.5 ч», «6 ч», «40 м»
    static func short(_ t: TimeInterval) -> String {
        let h = t / 3600
        if h < 1 { return "\(Int((t / 60).rounded())) м" }
        let r = (h * 2).rounded() / 2
        return r == r.rounded() ? "\(Int(r)) ч" : String(format: "%.1f ч", r)
    }
}

/// Блок на шкале дня
struct TimelineBlock: Equatable {
    var task: TaskSnapshot
    var start: Date
    var end: Date
    /// Колонка и число колонок в группе пересекающихся задач
    var lane: Int
    var lanes: Int
}

/// Пустое окно между задачами — по тапу добавляем задачу на это время
struct TimelineGap: Equatable {
    var start: Date
    var end: Date
}

enum Timeline {
    /// Часы шкалы: минимум 9–21, расширяется под задачи дня
    static func hours(_ blocks: [TimelineBlock], day: Date, _ cal: Calendar = RitmCalendar.calendar) -> ClosedRange<Int> {
        var lo = 9, hi = 21
        let dayStart = cal.startOfDay(for: day)
        for b in blocks {
            let s = Int(floor(b.start.timeIntervalSince(dayStart) / 3600))
            let e = Int(ceil(b.end.timeIntervalSince(dayStart) / 3600))
            lo = min(lo, max(0, s))
            hi = max(hi, min(24, e))
        }
        return lo...hi
    }

    /// Раскладка: пересекающиеся задачи встают рядом, а не друг на друга
    static func layout(day: Date, _ tasks: [TaskSnapshot], _ cal: Calendar = RitmCalendar.calendar) -> [TimelineBlock] {
        let dayEnd = cal.date(byAdding: .day, value: 1, to: cal.startOfDay(for: day))!
        let items = PlanMath.tasks(on: day, tasks, cal).compactMap { t -> TimelineBlock? in
            guard let s = t.startAt else { return nil }
            let e = min(max(t.dueAt ?? s, s.addingTimeInterval(15 * 60)), dayEnd)
            return TimelineBlock(task: t, start: s, end: e, lane: 0, lanes: 1)
        }
        var out: [TimelineBlock] = []
        var group: [TimelineBlock] = []
        var groupEnd = Date.distantPast
        func flush() {
            var laneEnds: [Date] = []
            var placed: [TimelineBlock] = []
            for var b in group {
                if let i = laneEnds.firstIndex(where: { $0 <= b.start }) { b.lane = i; laneEnds[i] = b.end }
                else { b.lane = laneEnds.count; laneEnds.append(b.end) }
                placed.append(b)
            }
            out += placed.map { var b = $0; b.lanes = laneEnds.count; return b }
            group = []
        }
        for b in items {
            if !group.isEmpty && b.start >= groupEnd { flush(); groupEnd = .distantPast }
            group.append(b)
            groupEnd = max(groupEnd, b.end)
        }
        if !group.isEmpty { flush() }
        return out
    }

    /// Окна от полутора часов между задачами в пределах шкалы; у сегодняшнего дня — только после «сейчас»
    static func gaps(_ blocks: [TimelineBlock], day: Date, now: Date, minLength: TimeInterval = 90 * 60,
                     _ cal: Calendar = RitmCalendar.calendar) -> [TimelineGap] {
        let range = hours(blocks, day: day, cal)
        let dayStart = cal.startOfDay(for: day)
        var cursor = dayStart.addingTimeInterval(Double(range.lowerBound) * 3600)
        let limit = dayStart.addingTimeInterval(Double(range.upperBound) * 3600)
        if cal.isDate(now, inSameDayAs: day) { cursor = max(cursor, NagPlanner.ceilMinute(now)) }
        if now >= limit { return [] }
        var out: [TimelineGap] = []
        for b in blocks.sorted(by: { $0.start < $1.start }) {
            if b.start.timeIntervalSince(cursor) >= minLength { out.append(TimelineGap(start: cursor, end: b.start)) }
            cursor = max(cursor, b.end)
        }
        if limit.timeIntervalSince(cursor) >= minLength { out.append(TimelineGap(start: cursor, end: limit)) }
        return out
    }
}

/// Итог дня на «Сейчас»: сколько сделано из запланированного на сегодня
struct DayProgress: Equatable {
    var done: Int
    var total: Int
    /// Сколько ещё запланировано на сегодня (не начатое + остаток текущей)
    var remaining: TimeInterval

    static func make(_ tasks: [TaskSnapshot], now: Date, _ cal: Calendar = RitmCalendar.calendar) -> DayProgress {
        let doneToday = tasks.filter { $0.status == .done && ($0.completedAt.map { cal.isDate($0, inSameDayAs: now) } ?? false) }
        let todo = NowScope.today(tasks, now: now, cal)
        let doing = tasks.filter { $0.status == .doing }
        let rest = todo.reduce(0) { $0 + max(0, $1.duration ?? 0) }
            + doing.reduce(0) { $0 + max(0, ($1.dueAt ?? now).timeIntervalSince(now)) }
        return DayProgress(done: doneToday.count, total: doneToday.count + todo.count + doing.count, remaining: rest)
    }

    var fraction: Double { total == 0 ? 0 : Double(done) / Double(total) }
}

/// Шкала дня в форме задачи: какие часы показать и с чем новая задача пересекается
enum FormDay {
    /// Часы вокруг задачи: по 2 часа до и после, минимум 4 часа
    static func window(start: Date, due: Date, _ cal: Calendar = RitmCalendar.calendar) -> ClosedRange<Int> {
        let dayStart = cal.startOfDay(for: start)
        let dayEnd = cal.date(byAdding: .day, value: 1, to: dayStart)!
        let s = Int(floor(start.timeIntervalSince(dayStart) / 3600))
        let e = Int(ceil(min(max(due, start), dayEnd).timeIntervalSince(dayStart) / 3600))
        var lo = max(0, s - 2)
        let hi = min(24, max(e + 2, lo + 4))
        if hi - lo < 4 { lo = max(0, hi - 4) }
        return lo...hi
    }

    /// Задачи «к выполнению» и «в работе», которые по времени налезают на [start, due)
    static func clashes(start: Date, due: Date, excluding id: UUID?, _ tasks: [TaskSnapshot]) -> [TaskSnapshot] {
        tasks.filter { t in
            guard t.id != id, t.status == .todo || t.status == .doing,
                  let s = t.startAt, let e = t.dueAt else { return false }
            return s < due && e > start
        }
        .sorted(by: TaskOrder.byStart)
    }
}
