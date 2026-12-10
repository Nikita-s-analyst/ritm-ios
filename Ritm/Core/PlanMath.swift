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
        .sorted { $0.startAt! < $1.startAt! }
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
