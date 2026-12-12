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
    @State private var adding: GapRequest?

    var body: some View {
        NavigationStack {
            ScrollViewReader { proxy in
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
            // сегодняшний день открываем на линии «сейчас», а не на 09:00
            .onAppear { scrollToNow(proxy) }
            .onChange(of: selectedDay) { scrollToNow(proxy) }
            .onChange(of: mode) { scrollToNow(proxy) }
            }
            .navigationTitle("План")
            .toolbar { ToolbarItem(placement: .topBarTrailing) { AddTaskButton(newTask: $newTask) } }
        }
        .sheet(item: $editing) { t in TaskFormView(mode: .edit(t)) }
        .sheet(item: $scheduling) { t in ScheduleSheet(task: t, day: selectedDay) }
        .sheet(item: $adding) { g in TaskFormView(mode: .create, start: g.start, due: min(g.end, g.start.addingTimeInterval(3600))) }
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

        let goals = store.goals()
        HStack(spacing: 4) {
            ForEach(PlanMath.weekDays(weekStart), id: \.self) { day in
                let busy = DayLoad.busy(on: day, all)
                let selected = cal.isDate(day, inSameDayAs: selectedDay)
                Button { selectedDay = day } label: {
                    VStack(spacing: 4) {
                        Text(RitmCalendar.weekdayShort[RitmCalendar.weekdayIndex(day)])
                            .font(.caption2.weight(.semibold)).foregroundStyle(Theme.secondaryText)
                        Text("\(cal.component(.day, from: day))")
                            .font(.headline)
                            .foregroundStyle(day < today ? Theme.secondaryText : .primary)
                        LoadBar(fraction: DayLoad.fraction(busy), dense: busy >= DayLoad.denseFrom)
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

        let busy = DayLoad.busy(on: selectedDay, all)
        HStack(alignment: .firstTextBaseline) {
            Text(dayTitle(selectedDay)).font(.title3.weight(.bold))
            Spacer()
            Text(busy > 0 ? "\(DayLoad.text(busy)) · \(DayLoad.label(busy))" : "свободно")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(busy >= DayLoad.denseFrom ? Theme.alarm : Theme.secondaryText)
        }
        .padding(.top, 8)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("dayHeader")

        TimelineView(.everyMinute) { ctx in
            DayTimeline(day: selectedDay, tasks: all, goals: goals, now: ctx.date,
                        onOpen: { editing = $0 },
                        onGap: { gap in adding = GapRequest(start: gap.start, end: gap.end) })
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

        let columns = Array(repeating: GridItem(.flexible(), spacing: 4), count: 7)
        LazyVGrid(columns: columns, spacing: 4) {
            ForEach(RitmCalendar.weekdayShort, id: \.self) { w in
                Text(w).font(.caption2.weight(.semibold)).foregroundStyle(Theme.secondaryText).padding(.bottom, 2)
            }
            ForEach(Array(PlanMath.monthGrid(monthStart).enumerated()), id: \.offset) { _, day in
                if let day {
                    let busy = DayLoad.busy(on: day, all)
                    let heat = DayLoad.heat(busy)
                    let dark = heat >= 0.45
                    Button { openWeek(day) } label: {
                        VStack(spacing: 1) {
                            Text("\(cal.component(.day, from: day))")
                                .font(.subheadline.weight(.bold))
                            if busy >= 60 {
                                Text(DayLoad.short(busy)).font(.system(size: 10, weight: .semibold)).opacity(0.8)
                            }
                        }
                        .foregroundStyle(dark ? Color(white: 0.05) : (day < today && busy < 60 ? Theme.secondaryText : .primary))
                        .frame(maxWidth: .infinity, minHeight: 46)
                        .background(heat > 0 ? Theme.accent.opacity(heat) : Color.white.opacity(0.03),
                                    in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        .overlay {
                            if cal.isDate(day, inSameDayAs: today) {
                                RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Color.white, lineWidth: 2)
                            }
                        }
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("mday-\(cal.component(.day, from: day))")
                    .accessibilityValue(busy >= 60 ? DayLoad.text(busy) : "свободно")
                } else {
                    Color.clear.frame(minHeight: 46)
                }
            }
        }

        HStack(spacing: 8) {
            Text("0 ч")
            LinearGradient(colors: [Color.white.opacity(0.03), Theme.accent.opacity(0.7)], startPoint: .leading, endPoint: .trailing)
                .frame(height: 8)
                .clipShape(Capsule())
            Text("8 ч+")
        }
        .font(.caption).foregroundStyle(Theme.secondaryText)
        .padding(.horizontal, 4)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Цвет — сколько часов занято: от 0 до 8 и больше")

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

    private func scrollToNow(_ proxy: ScrollViewProxy) {
        guard mode == .week, RitmCalendar.calendar.isDateInToday(selectedDay) else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
            withAnimation(.snappy) { proxy.scrollTo("nowAnchor", anchor: UnitPoint(x: 0.5, y: 0.35)) }
        }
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

}

/// Свободное окно, по которому тапнули: откроем форму с этим временем
struct GapRequest: Identifiable {
    let id = UUID()
    let start: Date
    let end: Date
}

/// Полоска загрузки под днём недели; красная — плотный день
struct LoadBar: View {
    let fraction: Double
    let dense: Bool
    var body: some View {
        ZStack(alignment: .leading) {
            Capsule().fill(Color.white.opacity(0.1))
            Capsule().fill(dense ? Theme.alarm : Theme.accent).frame(width: 26 * fraction)
        }
        .frame(width: 26, height: 4)
    }
}

/// День шкалой времени (макет H2): задачи блоками по часам, окна «Свободно», линия «сейчас»
struct DayTimeline: View {
    let day: Date
    let tasks: [TaskSnapshot]
    let goals: [GoalSnapshot]
    let now: Date
    let onOpen: (TaskSnapshot) -> Void
    let onGap: (TimelineGap) -> Void

    private let hourHeight: CGFloat = 46
    private let labelWidth: CGFloat = 40
    private let cal = RitmCalendar.calendar

    var body: some View {
        let blocks = Timeline.layout(day: day, tasks)
        let hours = Timeline.hours(blocks, day: day)
        let gaps = Timeline.gaps(blocks, day: day, now: now)
        let height = CGFloat(hours.upperBound - hours.lowerBound) * hourHeight + 14
        let dayStart = cal.startOfDay(for: day)
        let showNow = cal.isDate(now, inSameDayAs: day)
            && now >= dayStart.addingTimeInterval(Double(hours.lowerBound) * 3600)
            && now <= dayStart.addingTimeInterval(Double(hours.upperBound) * 3600)
        let nowY = y(now, hours)

        GeometryReader { geo in
            let laneWidth = geo.size.width - labelWidth - 8
            ZStack(alignment: .topLeading) {
                ForEach(Array(hours), id: \.self) { h in
                    let yy = CGFloat(h - hours.lowerBound) * hourHeight
                    HStack(spacing: 8) {
                        Text(String(format: "%02d:00", h % 24))
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(Color(white: 0.45))
                            .frame(width: labelWidth, alignment: .trailing)
                            .opacity(showNow && abs(nowY - yy) < 12 ? 0 : 1)
                        Rectangle().fill(Color.white.opacity(0.06)).frame(height: 1)
                    }
                    .frame(height: 14)
                    .offset(y: yy)
                }

                ForEach(Array(gaps.enumerated()), id: \.offset) { _, g in
                    Button { onGap(g) } label: {
                        Text("Свободно \(DayLoad.text(g.end.timeIntervalSince(g.start))) · тапни, чтобы добавить")
                            .font(.caption).foregroundStyle(Theme.secondaryText)
                            .frame(width: laneWidth, height: max(24, y(g.end, hours) - y(g.start, hours) - 4))
                            .overlay {
                                RoundedRectangle(cornerRadius: 10, style: .continuous)
                                    .strokeBorder(Color.white.opacity(0.18), style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
                            }
                    }
                    .buttonStyle(.plain)
                    .offset(x: labelWidth + 8, y: y(g.start, hours) + 7 + 2)
                    .accessibilityIdentifier("freeGap")
                }

                ForEach(blocks, id: \.task.id) { b in
                    let w = laneWidth / CGFloat(b.lanes)
                    let top = y(b.start, hours) + 7
                    let h = max(20, y(b.end, hours) - y(b.start, hours) - 2)
                    TimelineBlockView(block: b, color: color(b.task), goal: Theme.goal(b.task.goalID, in: goals), height: h)
                        .frame(width: w - 3, height: h)
                        .offset(x: labelWidth + 8 + CGFloat(b.lane) * w, y: top)
                        .onTapGesture { onOpen(b.task) }
                }

                if showNow {
                    HStack(spacing: 0) {
                        Text(RitmCalendar.hm(now))
                            .font(.caption2.weight(.bold).monospacedDigit())
                            .foregroundStyle(Theme.alarm)
                            .frame(width: labelWidth, alignment: .trailing)
                        Circle().fill(Theme.alarm).frame(width: 10, height: 10).padding(.leading, 2)
                        Rectangle().fill(Theme.alarm).frame(height: 2)
                    }
                    .frame(height: 14)
                    .offset(y: nowY)
                    .allowsHitTesting(false)
                    .accessibilityIdentifier("nowLine")
                }
            }
        }
        .frame(height: height)
        .overlay(alignment: .top) {
            if showNow {
                Color.clear.frame(height: 1).padding(.top, max(0, nowY)).id("nowAnchor")
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("dayTimeline")
    }

    private func y(_ d: Date, _ hours: ClosedRange<Int>) -> CGFloat {
        let base = cal.startOfDay(for: day).addingTimeInterval(Double(hours.lowerBound) * 3600)
        return CGFloat(d.timeIntervalSince(base) / 3600) * hourHeight
    }

    private func color(_ t: TaskSnapshot) -> Color {
        switch t.status {
        case .done: return Theme.backlog
        case .doing: return Theme.accent
        default: return Theme.taskColor(t, goals: goals)
        }
    }
}

struct TimelineBlockView: View {
    let block: TimelineBlock
    let color: Color
    let goal: GoalSnapshot?
    let height: CGFloat

    var body: some View {
        let t = block.task
        let done = t.status == .done
        let time = RitmCalendar.hm(block.start) + "–" + RitmCalendar.hm(block.end)
        let sub = goal.map { time + " · ◎ " + $0.title } ?? time
        Group {
            if height >= 38 {
                VStack(alignment: .leading, spacing: 2) {
                    title(t, done)
                    Text(sub).font(.caption2.weight(.semibold)).foregroundStyle(color).lineLimit(1)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: height >= 70 ? .topLeading : .leading)
                .padding(.vertical, height >= 70 ? 8 : 0)
            } else {
                HStack(spacing: 6) {
                    title(t, done).font(.caption.weight(.bold))
                    Spacer(minLength: 2)
                    Text(time).font(.caption2.weight(.semibold)).foregroundStyle(color).lineLimit(1).layoutPriority(1)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            }
        }
        .padding(.horizontal, 10)
        .background(color.opacity(0.18), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(alignment: .leading) {
            UnevenRoundedRectangle(topLeadingRadius: 10, bottomLeadingRadius: 10).fill(color).frame(width: 3)
        }
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("planRow")
    }

    private func title(_ t: TaskSnapshot, _ done: Bool) -> some View {
        Text(t.title)
            .font(.subheadline.weight(.bold))
            .strikethrough(done, color: Theme.secondaryText)
            .foregroundStyle(done ? Theme.secondaryText : .primary)
            .lineLimit(1)
    }
}
