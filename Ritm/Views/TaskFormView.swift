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
    @FocusState private var titleFocused: Bool

    init(mode: Mode) {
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
        case .edit(let t):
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
                    TextField("Описание", text: $notes, axis: .vertical)
                        .lineLimit(1...5)
                        .accessibilityIdentifier("notesField")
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
