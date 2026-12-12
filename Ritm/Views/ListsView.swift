import SwiftUI

/// Шит «Назначить время»: бэклог → К выполнению
struct ScheduleSheet: View {
    @EnvironmentObject private var store: TaskStore
    @Environment(\.dismiss) private var dismiss
    let task: TaskSnapshot
    @State private var start: Date
    @State private var due: Date
    @State private var error: String?

    init(task: TaskSnapshot, day: Date? = nil) {
        self.task = task
        var (s, d) = TaskRules.defaultTimes()
        if let day, !RitmCalendar.calendar.isDateInToday(day) {
            let cal = RitmCalendar.calendar
            s = cal.date(bySettingHour: 10, minute: 0, second: 0, of: day)!
            d = s.addingTimeInterval(TaskRules.defaultDuration)
        }
        _start = State(initialValue: task.startAt ?? s)
        _due = State(initialValue: task.dueAt ?? d)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    DatePicker("Начать к", selection: $start, displayedComponents: [.date, .hourAndMinute])
                    DatePicker("Закончить к", selection: $due, in: start.addingTimeInterval(60)..., displayedComponents: [.date, .hourAndMinute])
                } footer: {
                    if let error { Text(error).foregroundStyle(Theme.alarm) }
                }
            }
            .onChange(of: start) { old, new in
                // двигаем дедлайн вместе с началом, сохраняя длительность
                due = due.addingTimeInterval(new.timeIntervalSince(old))
            }
            .navigationTitle(task.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Отмена") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Сохранить") {
                        do {
                            try store.schedule(task.id, start: start, due: due)
                            dismiss()
                        } catch { self.error = error.localizedDescription }
                    }
                    .accessibilityIdentifier("saveSchedule")
                }
            }
        }
        .presentationDetents([.medium])
    }
}

/// Бэклог, сгруппированный по примерному периоду
struct BacklogView: View {
    @EnvironmentObject private var store: TaskStore
    @State private var scheduling: TaskSnapshot?
    @State private var editing: TaskSnapshot?

    struct BacklogGroup: Identifiable {
        let id: String
        let title: String
        let order: Double
        var tasks: [TaskSnapshot]
    }

    var body: some View {
        let groups = Self.groups(store.snapshots().filter { $0.status == .backlog }, now: .now)
        List {
            if groups.isEmpty {
                Text("Бэклог пуст").foregroundStyle(Theme.secondaryText)
            }
            ForEach(groups) { g in
                Section(g.title) {
                    ForEach(g.tasks) { t in
                        BacklogRow(task: t, onSchedule: { scheduling = t }, onOpen: { editing = t })
                            .swipeActions {
                                Button("Удалить", role: .destructive) { store.delete(t.id) }
                            }
                    }
                }
            }
        }
        .navigationTitle("Бэклог")
        .sheet(item: $scheduling) { t in ScheduleSheet(task: t) }
        .sheet(item: $editing) { t in TaskFormView(mode: .edit(t)) }
    }

    static func groups(_ tasks: [TaskSnapshot], now: Date, _ cal: Calendar = RitmCalendar.calendar) -> [BacklogGroup] {
        var dict: [String: BacklogGroup] = [:]
        let thisWeek = SoftPeriod.week(containing: now, cal)
        for t in tasks {
            let key: String, title: String, order: Double
            if let soft = t.soft {
                if soft.isPast(now: now, cal) {
                    key = "past"; title = "Прошедшие периоды"; order = -1
                } else if soft == thisWeek {
                    key = "w0"; title = "Эта неделя"; order = 0
                } else {
                    key = "\(soft.kind.rawValue)-\(soft.start.timeIntervalSince1970)"
                    let label = soft.label(now: now, cal)
                    title = label.prefix(1).uppercased() + label.dropFirst()
                    // недели раньше месяцев, внутри — по дате
                    order = soft.start.timeIntervalSince1970 / 1e10 + (soft.kind == .week ? 1 : 2)
                }
            } else {
                key = "none"; title = "Когда-нибудь"; order = 100
            }
            dict[key, default: BacklogGroup(id: key, title: title, order: order, tasks: [])].tasks.append(t)
        }
        return dict.values.sorted { $0.order < $1.order }
    }
}

struct BacklogRow: View {
    let task: TaskSnapshot
    let onSchedule: () -> Void
    let onOpen: () -> Void
    var body: some View {
        HStack(spacing: 10) {
            Button(action: onOpen) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(task.title).font(.body.weight(.semibold)).foregroundStyle(.primary)
                    if !task.notes.isEmpty {
                        HStack(spacing: 4) {
                            if !Links.find(in: task.notes).isEmpty { Image(systemName: "link") }
                            // превью — без ссылок и разметки, одной строкой
                            Text(NotesMarkdown.plain(task.notes)).lineLimit(1)
                        }
                        .font(.caption).foregroundStyle(Theme.secondaryText)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("backlogRow")
            Button("Назначить время", action: onSchedule)
                .secondaryGlass()
                .font(.caption.weight(.semibold))
                .accessibilityIdentifier("scheduleButton")
        }
    }
}

/// Готово за последние сутки
struct DoneView: View {
    @EnvironmentObject private var store: TaskStore
    @State private var reopening: TaskSnapshot?
    @State private var editing: TaskSnapshot?

    var body: some View {
        let now = Date.now
        let done = store.snapshots().filter { $0.status == .done && !$0.isArchived(now: now) }
            .sorted { ($0.completedAt ?? .distantPast) > ($1.completedAt ?? .distantPast) }
        List {
            Section {
                if done.isEmpty { Text("Пока ничего").foregroundStyle(Theme.secondaryText) }
                ForEach(done) { t in
                    VStack(alignment: .leading, spacing: 3) {
                        Text(t.title).font(.body.weight(.semibold))
                        if let c = t.completedAt {
                            Text("Готово в \(RitmCalendar.relative(c, now: now)) · в архив через \(Minutes.text(from: now, to: c.addingTimeInterval(TaskRules.archiveAfter)))")
                                .font(.caption).foregroundStyle(Theme.secondaryText)
                        }
                        if !t.result.isEmpty {
                            Text("Итог: " + t.result).font(.subheadline).foregroundStyle(Color(white: 0.8)).lineLimit(3)
                        }
                    }
                    .contentShape(Rectangle())
                    .onTapGesture { editing = t }
                    .swipeActions {
                        Button("Удалить", role: .destructive) { store.delete(t.id) }
                        Button("Вернуть") { reopening = t }.tint(Theme.todo)
                    }
                }
            } footer: {
                Text("Тапни задачу, чтобы дописать итог. Через 24 часа после закрытия задача уходит в архив (Ещё → Архив).")
            }
        }
        .navigationTitle("Готово")
        .sheet(item: $reopening) { t in ScheduleSheet(task: t) }
        .sheet(item: $editing) { t in TaskFormView(mode: .edit(t)) }
    }
}

/// Архив: всё, что закрыто больше суток назад
struct ArchiveView: View {
    @EnvironmentObject private var store: TaskStore
    var body: some View {
        let now = Date.now
        let archived = store.snapshots().filter { $0.isArchived(now: now) }
            .sorted { ($0.completedAt ?? .distantPast) > ($1.completedAt ?? .distantPast) }
        List {
            if archived.isEmpty { Text("Архив пуст").foregroundStyle(Theme.secondaryText) }
            ForEach(archived) { t in
                VStack(alignment: .leading, spacing: 3) {
                    Text(t.title)
                    if let c = t.completedAt {
                        Text(RitmCalendar.relative(c, now: now)).font(.caption).foregroundStyle(Theme.secondaryText)
                    }
                    if !t.result.isEmpty {
                        Text("Итог: " + t.result).font(.caption).foregroundStyle(Color(white: 0.75)).lineLimit(2)
                    }
                }
                .swipeActions { Button("Удалить", role: .destructive) { store.delete(t.id) } }
            }
        }
        .navigationTitle("Архив")
    }
}
