import SwiftUI

enum PlanMode: String, Hashable {
    case week, month
}

struct PlanView: View {
    @EnvironmentObject private var store: TaskStore
    @Binding var newTask: Bool
    @State private var mode: PlanMode = LaunchArgs.screen == "month" ? .month : .week
    @State private var selectedDay = RitmCalendar.calendar.startOfDay(for: .now)
    @State private var weekStart = RitmCalendar.startOfWeek(.now)
    @State private var monthStart = RitmCalendar.startOfMonth(.now)
    @State private var editing: TaskSnapshot?
    @State private var scheduling: TaskSnapshot?

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    Picker("Вид", selection: $mode) {
                        Text("Неделя").tag(PlanMode.week)
                        Text("Месяц").tag(PlanMode.month)
                    }
                    .pickerStyle(.segmented)
                    .accessibilityIdentifier("planMode")

                    if mode == .week { week } else { month }
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 24)
            }
            .navigationTitle("План")
            .toolbar { ToolbarItem(placement: .topBarTrailing) { AddTaskButton(newTask: $newTask) } }
        }
        .sheet(item: $editing) { t in TaskFormView(mode: .edit(t)) }
        .sheet(item: $scheduling) { t in ScheduleSheet(task: t, day: selectedDay) }
    }

    // MARK: неделя

    @ViewBuilder private var week: some View {
        let all = store.snapshots()
        let cal = RitmCalendar.calendar
        let today = cal.startOfDay(for: .now)

        HStack {
            Button { shiftWeek(-1) } label: { Image(systemName: "chevron.left") }
                .secondaryGlass().accessibilityIdentifier("prevWeek").accessibilityLabel("Предыдущая неделя")
            Spacer()
            Text(PlanMath.weekTitle(weekStart)).font(.headline).accessibilityIdentifier("weekTitle")
            Spacer()
            Button { shiftWeek(1) } label: { Image(systemName: "chevron.right") }
                .secondaryGlass().accessibilityIdentifier("nextWeek").accessibilityLabel("Следующая неделя")
        }

        HStack(spacing: 4) {
            ForEach(PlanMath.weekDays(weekStart), id: \.self) { day in
                let n = PlanMath.count(on: day, all)
                let selected = cal.isDate(day, inSameDayAs: selectedDay)
                Button { selectedDay = day } label: {
                    VStack(spacing: 3) {
                        Text(RitmCalendar.weekdayShort[RitmCalendar.weekdayIndex(day)])
                            .font(.caption2.weight(.semibold)).foregroundStyle(Theme.secondaryText)
                        Text("\(cal.component(.day, from: day))")
                            .font(.headline)
                            .foregroundStyle(day < today ? Theme.secondaryText : .primary)
                        Text(n > 0 ? "\(n)" : " ")
                            .font(.caption2.weight(.semibold)).foregroundStyle(Theme.secondaryText)
                    }
                    .frame(maxWidth: .infinity, minHeight: 68)
                    .background(selected ? Color.white.opacity(0.14) : .clear, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                    .overlay {
                        if cal.isDate(day, inSameDayAs: today) {
                            RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(Theme.accent.opacity(0.6))
                        }
                    }
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("day-\(cal.component(.day, from: day))")
                .accessibilityValue(selected ? "выбран" : "")
            }
        }

        let dayTasks = PlanMath.tasks(on: selectedDay, all)
        SectionHeader(title: dayTitle(selectedDay), trailing: tasksCount(dayTasks.count))
            .accessibilityIdentifier("dayHeader")
        if dayTasks.isEmpty {
            Text("Ничего не запланировано").foregroundStyle(Theme.secondaryText).card()
        }
        ForEach(dayTasks) { t in
            PlanRow(task: t).onTapGesture { editing = t }
        }

        let soft = PlanMath.softForWeek(weekStart, all)
        if !soft.isEmpty {
            SectionHeader(title: "Без времени на этой неделе")
            VStack(spacing: 0) {
                ForEach(soft) { t in
                    BacklogRow(task: t, onSchedule: { scheduling = t }, onOpen: { editing = t })
                        .padding(.horizontal, 16).padding(.vertical, 10)
                }
            }
            .background(Theme.card, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        }
    }

    // MARK: месяц

    @ViewBuilder private var month: some View {
        let all = store.snapshots()
        let cal = RitmCalendar.calendar
        let today = cal.startOfDay(for: .now)

        HStack {
            Text(PlanMath.monthTitle(monthStart)).font(.title3.weight(.bold)).accessibilityIdentifier("monthTitle")
            Spacer()
            Button { shiftMonth(-1) } label: { Image(systemName: "chevron.left") }
                .secondaryGlass().accessibilityIdentifier("prevMonth").accessibilityLabel("Предыдущий месяц")
            Button { shiftMonth(1) } label: { Image(systemName: "chevron.right") }
                .secondaryGlass().accessibilityIdentifier("nextMonth").accessibilityLabel("Следующий месяц")
        }

        let columns = Array(repeating: GridItem(.flexible(), spacing: 2), count: 7)
        LazyVGrid(columns: columns, spacing: 2) {
            ForEach(RitmCalendar.weekdayShort, id: \.self) { w in
                Text(w).font(.caption2.weight(.semibold)).foregroundStyle(Theme.secondaryText).padding(.bottom, 4)
            }
            ForEach(Array(PlanMath.monthGrid(monthStart).enumerated()), id: \.offset) { _, day in
                if let day {
                    let n = PlanMath.count(on: day, all)
                    Button { openWeek(day) } label: {
                        VStack(spacing: 2) {
                            Text("\(cal.component(.day, from: day))")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(day < today ? Theme.secondaryText : .primary)
                            Text(n > 0 ? "\(n)" : " ").font(.caption2.weight(.semibold)).foregroundStyle(Theme.secondaryText)
                        }
                        .frame(maxWidth: .infinity, minHeight: 48)
                        .background(cal.isDate(day, inSameDayAs: today) ? Color.white.opacity(0.14) : .clear,
                                    in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("mday-\(cal.component(.day, from: day))")
                } else {
                    Color.clear.frame(minHeight: 48)
                }
            }
        }

        let soft = PlanMath.softForMonth(monthStart, all)
        SectionHeader(title: "Без времени в этом месяце", trailing: soft.isEmpty ? nil : "\(soft.count)")
        if soft.isEmpty {
            Text("Нет задач с примерным периодом").foregroundStyle(Theme.secondaryText).card()
        } else {
            VStack(spacing: 0) {
                ForEach(soft) { t in
                    HStack {
                        Text(t.title).font(.body.weight(.semibold))
                        Spacer()
                        if let s = t.soft { Chip(text: s.label(), color: Theme.backlog) }
                    }
                    .padding(.horizontal, 16).frame(minHeight: 52)
                    .contentShape(Rectangle())
                    .onTapGesture { editing = t }
                }
            }
            .background(Theme.card, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        }
    }

    // MARK: служебное

    private func openWeek(_ day: Date) {
        selectedDay = day
        weekStart = RitmCalendar.startOfWeek(day)
        mode = .week
    }

    private func shiftWeek(_ n: Int) {
        let cal = RitmCalendar.calendar
        weekStart = cal.date(byAdding: .day, value: 7 * n, to: weekStart)!
        selectedDay = cal.date(byAdding: .day, value: 7 * n, to: selectedDay)!
    }

    private func shiftMonth(_ n: Int) {
        monthStart = RitmCalendar.calendar.date(byAdding: .month, value: n, to: monthStart)!
    }

    private func dayTitle(_ day: Date) -> String {
        let cal = RitmCalendar.calendar
        let wd = RitmCalendar.weekdayShort[RitmCalendar.weekdayIndex(day)].lowercased()
        let base = "\(wd) \(cal.component(.day, from: day))"
        if cal.isDateInToday(day) { return "Сегодня, " + base }
        if cal.isDateInTomorrow(day) { return "Завтра, " + base }
        return base.prefix(1).uppercased() + base.dropFirst() + " " + RitmCalendar.monthGenitive[cal.component(.month, from: day) - 1]
    }

    private func tasksCount(_ n: Int) -> String {
        let m10 = n % 10, m100 = n % 100
        let word = (m10 == 1 && m100 != 11) ? "задача" : ((2...4).contains(m10) && !(12...14).contains(m100)) ? "задачи" : "задач"
        return "\(n) \(word)"
    }
}

/// Строка в плане дня
struct PlanRow: View {
    let task: TaskSnapshot
    var body: some View {
        HStack(spacing: 14) {
            VStack(alignment: .leading, spacing: 2) {
                Text(task.startAt.map { RitmCalendar.hm($0) } ?? "—").font(.headline)
                if let due = task.dueAt { Text("→ " + RitmCalendar.hm(due)).font(.caption).foregroundStyle(Theme.secondaryText) }
            }
            .frame(width: 56, alignment: .leading)
            Text(task.title).font(.body.weight(.semibold))
                .strikethrough(task.status == .done, color: Theme.secondaryText)
                .foregroundStyle(task.status == .done ? Theme.secondaryText : .primary)
            Spacer(minLength: 0)
            StatusDot(status: task.status)
        }
        .padding(.vertical, 10).padding(.horizontal, 16)
        .frame(maxWidth: .infinity, minHeight: 58, alignment: .leading)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("planRow")
    }
}
