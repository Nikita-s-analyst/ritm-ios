import SwiftUI

/// Нажали «В работу», а в работе уже другая задача
struct TakeConflict: Identifiable, Equatable {
    let newID: UUID
    let currentID: UUID
    var id: UUID { newID }
}

/// Действия над задачами, общие для экранов: взять в работу с вопросом про текущую, завершить, сдвинуть.
struct TaskActions: ViewModifier {
    @EnvironmentObject private var store: TaskStore
    @EnvironmentObject private var notifications: NotificationManager
    @Binding var conflict: TakeConflict?
    @State private var returning: TakeConflict?
    @State private var returnStart = Date()
    @State private var error: String?

    func body(content: Content) -> some View {
        content
            .confirmationDialog(conflictTitle, isPresented: Binding(get: { conflict != nil }, set: { if !$0 { conflict = nil } }),
                                titleVisibility: .visible, presenting: conflict) { c in
                Button("Готово") {
                    perform { try store.complete(c.currentID); try store.take(c.newID) }
                }
                .accessibilityIdentifier("conflictDone")
                Button("Вернуть в «К выполнению»") {
                    returnStart = Date().addingTimeInterval(3600)
                    returning = c
                }
                .accessibilityIdentifier("conflictReturn")
                Button("Отмена", role: .cancel) {}
            }
            .sheet(item: $returning) { c in
                NavigationStack {
                    Form {
                        Section {
                            DatePicker("Начать к", selection: $returnStart, displayedComponents: [.date, .hourAndMinute])
                                .accessibilityIdentifier("returnStart")
                        } footer: {
                            Text("Длительность задачи сохранится. Без нового времени она начала бы пинать сразу.")
                        }
                    }
                    .navigationTitle(store.snapshot(c.currentID)?.title ?? "Задача")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) { Button("Отмена") { returning = nil } }
                        ToolbarItem(placement: .confirmationAction) {
                            Button("Сохранить") {
                                perform { try store.returnToTodo(c.currentID, newStart: returnStart); try store.take(c.newID) }
                                returning = nil
                            }
                            .accessibilityIdentifier("saveReturn")
                        }
                    }
                }
                .presentationDetents([.medium])
            }
            .alert("Не получилось", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
                Button("Ок", role: .cancel) {}
            } message: { Text(error ?? "") }
            .onChange(of: notifications.pendingConflictTaskID, initial: true) { _, id in
                guard let id else { return }
                notifications.clearConflict()
                take(id)
            }
    }

    private var conflictTitle: String {
        guard let c = conflict, let cur = store.snapshot(c.currentID) else { return "" }
        return "Что с «\(cur.title)»?"
    }

    private func take(_ id: UUID) {
        do {
            try store.take(id)
        } catch RuleError.anotherInProgress(let current) {
            conflict = TakeConflict(newID: id, currentID: current)
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func perform(_ f: () throws -> Void) {
        do { try f() } catch { self.error = error.localizedDescription }
    }
}

extension View {
    func taskActions(conflict: Binding<TakeConflict?>) -> some View { modifier(TaskActions(conflict: conflict)) }
}

struct NowView: View {
    @EnvironmentObject private var store: TaskStore
    @Binding var newTask: Bool
    @State private var editing: TaskSnapshot?
    @State private var conflict: TakeConflict?
    @State private var error: String?

    var body: some View {
        NavigationStack {
            TimelineView(.everyMinute) { ctx in
                content(now: ctx.date)
            }
            .navigationTitle("Сейчас")
            .toolbar { ToolbarItem(placement: .topBarTrailing) { AddTaskButton(newTask: $newTask) } }
        }
        .sheet(item: $editing) { t in TaskFormView(mode: .edit(t)) }
        .taskActions(conflict: $conflict)
        .alert("Не получилось", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
            Button("Ок", role: .cancel) {}
        } message: { Text(error ?? "") }
    }

    @ViewBuilder
    private func content(now: Date) -> some View {
        let all = store.snapshots()
        let goals = store.goals()
        let current = all.first { $0.status == .doing }
        let next = NowScope.today(all, now: now)
        let upcoming = NowScope.upcoming(all)

        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                SigningBanner(now: now)
                Text(dateLine(now)).font(.footnote.weight(.semibold)).foregroundStyle(Theme.secondaryText)

                if let current {
                    CurrentCard(task: current, now: now,
                                goalLabel: GoalRules.label(goalID: current.goalID, stageID: current.stageID, goals: goals),
                                onDone: { run { try store.complete(current.id) } },
                                onSnooze: { d in run { try store.snooze(current.id, by: d) } },
                                onOpen: { editing = current })
                } else {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Сейчас ничего не в работе").font(.headline)
                        Text(upcoming.map { u in
                            "Следующая: \(u.title)" + (u.startAt.map { " · " + RitmCalendar.relative($0, now: now) } ?? "")
                        } ?? "Добавь задачу кнопкой «+»")
                            .font(.subheadline).foregroundStyle(Theme.secondaryText)
                    }
                    .card()
                    .accessibilityIdentifier("emptyCurrent")
                }

                SectionHeader(title: "Дальше", trailing: "К выполнению · \(next.count)")
                if next.isEmpty {
                    Text("На сегодня задач нет").foregroundStyle(Theme.secondaryText).card()
                        .accessibilityIdentifier("todayEmpty")
                }
                ForEach(next) { t in
                    TodoRow(task: t, now: now,
                            goalLabel: GoalRules.label(goalID: t.goalID, stageID: t.stageID, goals: goals),
                            onTake: { take(t.id) },
                            onOpen: { editing = t })
                }

            }
            .padding(.horizontal, 16)
            .padding(.bottom, 24)
        }
    }

    private func dateLine(_ now: Date) -> String {
        let cal = RitmCalendar.calendar
        let wd = ["понедельник", "вторник", "среда", "четверг", "пятница", "суббота", "воскресенье"][RitmCalendar.weekdayIndex(now, cal)]
        return (wd + ", " + RitmCalendar.dayMonth(now, cal)).uppercased()
    }

    private func run(_ f: () throws -> Void) {
        do { try f() } catch { self.error = error.localizedDescription }
    }

    /// Взять в работу; если занято — спросить про текущую
    private func take(_ id: UUID) {
        do {
            try store.take(id)
        } catch RuleError.anotherInProgress(let current) {
            conflict = TakeConflict(newID: id, currentID: current)
        } catch {
            self.error = error.localizedDescription
        }
    }
}

struct LinkRow: View {
    let dot: TaskStatus
    let title: String
    let count: Int
    var body: some View {
        HStack(spacing: 10) {
            StatusDot(status: dot)
            Text(title).font(.body.weight(.semibold)).foregroundStyle(.primary)
            Spacer()
            Text("\(count)").foregroundStyle(Theme.secondaryText)
            Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(Theme.secondaryText)
        }
        .padding(.horizontal, 16)
        .frame(minHeight: 52)
        .contentShape(Rectangle())
    }
}

/// Задача в работе — крупная карточка
struct CurrentCard: View {
    let task: TaskSnapshot
    let now: Date
    var goalLabel: String? = nil
    let onDone: () -> Void
    let onSnooze: (TimeInterval) -> Void
    let onOpen: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("В РАБОТЕ").font(.caption.weight(.bold)).tracking(0.6).foregroundStyle(Theme.accent)
                Spacer()
                if task.isOverdue(now: now), let due = task.dueAt {
                    Chip(text: "Просрочено \(Minutes.text(from: due, to: now))", color: Theme.alarm)
                        .accessibilityIdentifier("overdueChip")
                }
            }
            Button(action: onOpen) {
                Text(task.title).font(.title2.weight(.bold)).multilineTextAlignment(.leading)
                    .foregroundStyle(.primary)
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("currentTitle")
            Text(timeLine).font(.subheadline).foregroundStyle(Color(white: 0.8))
            if !task.notes.isEmpty {
                NotesText(text: task.notes)
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.black.opacity(0.2), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            }
            if let goalLabel {
                Text(goalLabel).font(.caption.weight(.semibold)).foregroundStyle(Color(white: 0.8))
                    .padding(.horizontal, 10).padding(.vertical, 4)
                    .background(Color.white.opacity(0.08), in: Capsule())
                    .accessibilityIdentifier("goalChip")
            }
            HStack(spacing: 10) {
                Button(action: onDone) {
                    Text("Готово").font(.body.weight(.bold)).frame(maxWidth: .infinity)
                }
                .primaryGlass()
                .controlSize(.large)
                .accessibilityIdentifier("currentDone")
                Menu {
                    Button("+15 минут") { onSnooze(15 * 60) }
                    Button("+1 час") { onSnooze(3600) }
                } label: {
                    Text("Сдвинуть").font(.body.weight(.semibold)).frame(maxWidth: .infinity)
                }
                .secondaryGlass()
                .controlSize(.large)
                .accessibilityIdentifier("currentSnooze")
            }
            .padding(.top, 4)
        }
        .card(tint: Theme.accent)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("currentCard")
    }

    private var timeLine: String {
        var parts: [String] = []
        if let taken = task.takenAt { parts.append("Взял в " + RitmCalendar.hm(taken)) }
        if let due = task.dueAt { parts.append("закончить к " + RitmCalendar.relative(due, now: now)) }
        return parts.joined(separator: " · ")
    }
}

/// Строка «К выполнению»: время слева, название, кнопка «В работу»
struct TodoRow: View {
    let task: TaskSnapshot
    let now: Date
    var goalLabel: String? = nil
    let onTake: () -> Void
    let onOpen: () -> Void

    @State private var expanded = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
        HStack(spacing: 12) {
            Button(action: onOpen) {
                HStack(spacing: 14) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(startText).font(.headline).foregroundStyle(burning ? Theme.accent : .primary)
                        if let due = task.dueAt {
                            Text("→ " + RitmCalendar.hm(due)).font(.caption).foregroundStyle(Theme.secondaryText)
                        }
                    }
                    .frame(width: 64, alignment: .leading)
                    VStack(alignment: .leading, spacing: 6) {
                        Text(task.title).font(.body.weight(.semibold)).multilineTextAlignment(.leading)
                            .foregroundStyle(.primary)
                        if let goalLabel {
                            Text(goalLabel).font(.caption).foregroundStyle(Theme.secondaryText)
                                .lineLimit(2).fixedSize(horizontal: false, vertical: true)
                                .accessibilityIdentifier("goalChip")
                        }
                        if burning, let s = task.startAt {
                            Chip(text: "Пора · \(Minutes.text(from: s, to: now))", color: Theme.accent)
                        }
                    }
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("todoRow")

            Button("В работу", action: onTake)
                .secondaryGlass()
                .font(.subheadline.weight(.semibold))
                .accessibilityIdentifier("takeButton")
        }
        if !task.notes.isEmpty {
            Button {
                withAnimation(.snappy) { expanded.toggle() }
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: Links.find(in: task.notes).isEmpty ? "text.alignleft" : "link")
                    Text(expanded ? "Скрыть описание" : "Описание")
                    Image(systemName: expanded ? "chevron.up" : "chevron.down")
                }
                .font(.caption.weight(.semibold))
                .foregroundStyle(Theme.secondaryText)
                .padding(.leading, 78)
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("toggleNotes")
            if expanded {
                NotesText(text: task.notes)
                    .padding(.leading, 78)
                    .transition(.opacity)
            }
        }
        }
        .padding(.vertical, 12)
        .padding(.horizontal, 14)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
    }

    private var burning: Bool { task.isStartBurning(now: now) }

    private var startText: String {
        guard let s = task.startAt else { return "—" }
        let cal = RitmCalendar.calendar
        if cal.isDate(s, inSameDayAs: now) { return RitmCalendar.hm(s, cal) }
        if let tomorrow = cal.date(byAdding: .day, value: 1, to: now), cal.isDate(s, inSameDayAs: tomorrow) { return "Завтра" }
        return "\(cal.component(.day, from: s)) " + String(RitmCalendar.monthGenitive[cal.component(.month, from: s) - 1].prefix(3))
    }
}

/// Плашка «подпись скоро закончится»
struct SigningBanner: View {
    let now: Date
    var body: some View {
        if let expiry = Signing.expirationDate(), Signing.shouldWarn(expiry, now: now) {
            let days = Signing.daysLeft(until: expiry, now: now)
            HStack(spacing: 10) {
                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(Theme.alarm)
                Text(days <= 0 ? "Подпись заканчивается сегодня — переподпиши через Sideloadly"
                     : "Подпись закончится через \(days) дн. — переподпиши через Sideloadly")
                    .font(.subheadline.weight(.semibold))
            }
            .card(tint: Theme.alarm)
        }
    }
}
