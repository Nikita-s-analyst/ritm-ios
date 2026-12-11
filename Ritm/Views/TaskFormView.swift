import SwiftUI

/// Создание и правка задачи
struct TaskFormView: View {
    enum Mode {
        case create
        case edit(TaskSnapshot)
    }

    enum SoftChoice: String, CaseIterable, Identifiable {
        case none, thisWeek, nextWeek, thisMonth, nextMonth, keep
        var id: String { rawValue }
    }

    @EnvironmentObject private var store: TaskStore
    @Environment(\.dismiss) private var dismiss

    let mode: Mode
    @State private var title: String
    @State private var notes: String
    @State private var status: TaskStatus
    @State private var start: Date
    @State private var due: Date
    @State private var soft: SoftChoice
    @State private var error: String?
    @State private var confirmDelete = false
    @State private var goalID: UUID?
    @State private var stageID: UUID?
    @FocusState private var titleFocused: Bool

    /// goalID/stageID — подставить цель и этап (кнопка «+ Задача в этап»)
    init(mode: Mode, goalID: UUID? = nil, stageID: UUID? = nil) {
        self.mode = mode
        let (s, d) = TaskRules.defaultTimes()
        switch mode {
        case .create:
            _title = State(initialValue: "")
            _notes = State(initialValue: "")
            _status = State(initialValue: .todo)
            _start = State(initialValue: s)
            _due = State(initialValue: d)
            _soft = State(initialValue: .none)
            _goalID = State(initialValue: goalID)
            _stageID = State(initialValue: stageID)
        case .edit(let t):
            _goalID = State(initialValue: t.goalID)
            _stageID = State(initialValue: t.stageID)
            _title = State(initialValue: t.title)
            _notes = State(initialValue: t.notes)
            _status = State(initialValue: t.status)
            _start = State(initialValue: t.startAt ?? s)
            _due = State(initialValue: t.dueAt ?? d)
            _soft = State(initialValue: t.soft == nil ? .none : .keep)
        }
    }

    private var existing: TaskSnapshot? {
        if case .edit(let t) = mode { return t }
        return nil
    }

    /// Статус можно выбирать только между бэклогом и «к выполнению»; в работе и готово меняются кнопками
    private var statusEditable: Bool { status == .backlog || status == .todo }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Название", text: $title, axis: .vertical)
                        .font(.body.weight(.semibold))
                        .focused($titleFocused)
                        .accessibilityIdentifier("titleField")
                    TextField("Описание — можно со ссылками", text: $notes, axis: .vertical)
                        .lineLimit(1...8)
                        .accessibilityIdentifier("notesField")
                }

                let links = Links.find(in: notes)
                if !links.isEmpty {
                    Section("Ссылки") {
                        ForEach(Array(links.enumerated()), id: \.offset) { _, url in
                            Link(destination: url) {
                                Label(Links.short(url), systemImage: "arrow.up.right.square")
                            }
                            .accessibilityIdentifier("noteLink")
                        }
                    }
                }

                Section {
                    if statusEditable {
                        Picker("Статус", selection: $status) {
                            Text("Бэклог").tag(TaskStatus.backlog)
                            Text("К выполнению").tag(TaskStatus.todo)
                        }
                        .pickerStyle(.segmented)
                        .accessibilityIdentifier("statusPicker")
                    } else {
                        LabeledContent("Статус", value: status.title)
                    }
                }

                if status == .todo || status == .doing {
                    Section {
                        DatePicker("Начать к", selection: $start, displayedComponents: [.date, .hourAndMinute])
                            .accessibilityIdentifier("startPicker")
                        DatePicker("Закончить к", selection: $due, displayedComponents: [.date, .hourAndMinute])
                            .accessibilityIdentifier("duePicker")
                    } footer: {
                        Text(status == .todo
                             ? "С «начать к» приложение пинает каждую минуту, пока не нажмёшь «В работе»."
                             : "После «закончить к» приложение пинает каждую минуту, пока не нажмёшь «Готово».")
                    }
                } else if status == .backlog {
                    Section {
                        Picker("Примерно когда", selection: $soft) {
                            Text("Когда-нибудь").tag(SoftChoice.none)
                            if let s = existing?.soft {
                                Text(s.label().prefix(1).uppercased() + s.label().dropFirst()).tag(SoftChoice.keep)
                            }
                            Text("Эта неделя").tag(SoftChoice.thisWeek)
                            Text("Следующая неделя").tag(SoftChoice.nextWeek)
                            Text("Этот месяц").tag(SoftChoice.thisMonth)
                            Text("Следующий месяц").tag(SoftChoice.nextMonth)
                        }
                        .accessibilityIdentifier("softPicker")
                    } footer: {
                        Text("Бэклог не пинает. Задачи с примерным периодом видны во вкладке «План».")
                    }
                }

                goalSection

                if let error {
                    Section { Text(error).foregroundStyle(Theme.alarm).accessibilityIdentifier("formError") }
                }

                if existing != nil {
                    Section {
                        Button("Удалить задачу", role: .destructive) { confirmDelete = true }
                            .accessibilityIdentifier("deleteTask")
                    }
                }
            }
            .onChange(of: start) { old, new in
                due = due.addingTimeInterval(new.timeIntervalSince(old))
            }
            .navigationTitle(existing == nil ? "Новая задача" : "Задача")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Отмена") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Сохранить", action: save).accessibilityIdentifier("saveTask")
                }
            }
            .confirmationDialog("Удалить задачу?", isPresented: $confirmDelete, titleVisibility: .visible) {
                Button("Удалить", role: .destructive) {
                    if let id = existing?.id { store.delete(id) }
                    dismiss()
                }
                .accessibilityIdentifier("confirmDelete")
            }
            .onAppear { if existing == nil { titleFocused = true } }
        }
    }

    /// Цели в выборе: активные + уже выбранная (даже если она выполнена)
    private var goalOptions: [GoalSnapshot] {
        store.goals().filter { !$0.isCompleted || $0.id == goalID }
    }

    @ViewBuilder private var goalSection: some View {
        let options = goalOptions
        if !options.isEmpty || goalID != nil {
            Section {
                Picker("Цель", selection: $goalID) {
                    Text("Без цели").tag(UUID?.none)
                    ForEach(options) { g in Text(g.title).tag(Optional(g.id)) }
                }
                .accessibilityIdentifier("goalPicker")
                if let g = options.first(where: { $0.id == goalID }) {
                    Picker("Этап", selection: $stageID) {
                        Text("Без этапа").tag(UUID?.none)
                        ForEach(Array(g.stages.enumerated()), id: \.element.id) { i, st in
                            Text("\(i + 1) · \(st.title)").tag(Optional(st.id))
                        }
                    }
                    .accessibilityIdentifier("stagePicker")
                }
            } header: {
                Text("Цель")
            } footer: {
                Text("Без цели — обычная задача. При выборе цели подставляется её текущий этап.")
            }
            .onChange(of: goalID) { old, new in
                guard old != new else { return }
                stageID = new.flatMap { id in store.goal(id)?.currentStage?.id }
            }
        }
    }

    private func softPeriod(now: Date = .now) -> SoftPeriod? {
        let cal = RitmCalendar.calendar
        switch soft {
        case .none: return nil
        case .keep: return existing?.soft
        case .thisWeek: return .week(containing: now)
        case .nextWeek: return .week(containing: cal.date(byAdding: .day, value: 7, to: now)!)
        case .thisMonth: return .month(containing: now)
        case .nextMonth: return .month(containing: cal.date(byAdding: .month, value: 1, to: now)!)
        }
    }

    private func save() {
        var t = existing ?? TaskSnapshot(title: "", status: status)
        t.title = title
        t.notes = notes.trimmingCharacters(in: .whitespacesAndNewlines)
        t.status = status
        t.goalID = goalID
        t.stageID = goalID == nil ? nil : stageID
        switch status {
        case .backlog:
            t.startAt = nil
            t.dueAt = nil
            t.soft = softPeriod()
        case .todo, .doing:
            t.startAt = start
            t.dueAt = due
            t.soft = nil
        case .done:
            break
        }
        do {
            if existing == nil { try store.create(t) } else { try store.update(t) }
            dismiss()
        } catch {
            self.error = error.localizedDescription
        }
    }
}
