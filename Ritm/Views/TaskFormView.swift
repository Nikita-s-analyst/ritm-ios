import SwiftUI

/// Создание и правка задачи (макет H1): тип плитками, время вручную, цель с прогрессом, описание, чек-лист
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
    @State private var checklist: [CheckItem]
    @State private var result: String
    @State private var error: String?
    @State private var confirmDelete = false
    @State private var goalID: UUID?
    @State private var stageID: UUID?
    @FocusState private var titleFocused: Bool
    @FocusState private var notesFocused: Bool
    /// Описание показываем отрисованным Markdown, а исходный текст — только когда правишь
    @State private var editingNotes = false
    /// id черновика новой задачи — чтобы шкала дня рисовала её отдельно от остальных
    @State private var draftID = UUID()

    /// goalID/stageID — подставить цель и этап (кнопка «+ Задача в этап»);
    /// start/due — подставить время (тап по свободному окну на шкале дня)
    init(mode: Mode, goalID: UUID? = nil, stageID: UUID? = nil, start presetStart: Date? = nil, due presetDue: Date? = nil) {
        self.mode = mode
        let (s, d) = TaskRules.defaultTimes()
        switch mode {
        case .create:
            _title = State(initialValue: "")
            _notes = State(initialValue: "")
            _status = State(initialValue: .todo)
            _start = State(initialValue: presetStart ?? s)
            _due = State(initialValue: presetDue ?? presetStart.map { $0.addingTimeInterval(3600) } ?? d)
            _soft = State(initialValue: .none)
            _goalID = State(initialValue: goalID)
            _stageID = State(initialValue: stageID)
            _checklist = State(initialValue: [])
            _result = State(initialValue: "")
        case .edit(let t):
            _goalID = State(initialValue: t.goalID)
            _stageID = State(initialValue: t.stageID)
            _title = State(initialValue: t.title)
            _notes = State(initialValue: t.notes)
            _status = State(initialValue: t.status)
            _start = State(initialValue: t.startAt ?? s)
            _due = State(initialValue: t.dueAt ?? d)
            _soft = State(initialValue: t.soft == nil ? .none : .keep)
            _checklist = State(initialValue: t.checklist)
            _result = State(initialValue: t.result)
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
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    TextField("Название задачи", text: $title, axis: .vertical)
                        .font(.title2.weight(.bold))
                        .focused($titleFocused)
                        .padding(.horizontal, 4)
                        .padding(.top, 8)
                        .accessibilityIdentifier("titleField")

                    statusTiles

                    if status == .todo || status == .doing {
                        timeCard
                        dayCard
                    } else if status == .backlog {
                        softCard
                    }

                    goalCard
                    notesCard
                    checklistCard
                    if status == .done { resultCard }

                    if let error {
                        Text(error).font(.subheadline).foregroundStyle(Theme.alarm)
                            .padding(.horizontal, 4)
                            .accessibilityIdentifier("formError")
                    }

                    if existing != nil {
                        Button(role: .destructive) { confirmDelete = true } label: {
                            Text("Удалить задачу").font(.body.weight(.semibold)).frame(maxWidth: .infinity)
                        }
                        .secondaryGlass()
                        .tint(Theme.alarm)
                        .controlSize(.large)
                        .padding(.top, 8)
                        .accessibilityIdentifier("deleteTask")
                    }
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 32)
            }
            .scrollDismissesKeyboard(.interactively)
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

    // MARK: тип задачи

    @ViewBuilder private var statusTiles: some View {
        if statusEditable {
            HStack(spacing: 10) {
                tile(.backlog, "Бэклог", "без времени, не пинает")
                tile(.todo, "К выполнению", "со временем, пинает")
            }
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("statusPicker")
        } else {
            HStack(spacing: 8) {
                StatusDot(status: status)
                Text(status.title).font(.subheadline.weight(.semibold))
                Spacer()
                Text(status == .doing ? "закрывается кнопкой «Готово»" : "открыть обратно — «Вернуть»")
                    .font(.caption).foregroundStyle(Theme.secondaryText)
            }
            .padding(14)
            .background(Theme.card, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        }
    }

    private func tile(_ s: TaskStatus, _ name: String, _ hint: String) -> some View {
        let on = status == s
        return Button { withAnimation(.snappy) { status = s } } label: {
            VStack(alignment: .leading, spacing: 2) {
                Text(name).font(.subheadline.weight(.bold)).foregroundStyle(on ? Theme.accent : .primary)
                Text(hint).font(.caption).foregroundStyle(on ? Color(white: 0.8) : Theme.secondaryText)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 14).padding(.vertical, 12)
            .background(on ? Theme.accent.opacity(0.16) : Theme.card, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .strokeBorder(on ? Theme.accent.opacity(0.6) : Color.white.opacity(0.1))
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier(s == .backlog ? "statusBacklog" : "statusTodo")
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    // MARK: время — вручную, без быстрых кнопок

    private var timeCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            timeRow("Начать", $start, id: "startPicker")
            Divider().overlay(Color.white.opacity(0.08))
            timeRow("Закончить", $due, id: "duePicker")
            Text(status == .todo
                 ? "С «начать» приложение пинает каждую минуту, пока не нажмёшь «В работу». Время подстроится под факт: старт — когда взял, конец — когда нажал «Готово»."
                 : "В «закончить» придёт одно напоминание: «Готово» или «Не готово». Конец запишется, когда нажмёшь «Готово».")
                .font(.caption).foregroundStyle(Theme.secondaryText)
        }
        .formCard()
    }

    /// Шкала дня, выбранного в «Начать»: занятое время и пересечения
    private var dayCard: some View {
        TimelineView(.everyMinute) { ctx in
            FormDayView(start: start, due: due, draftID: existing?.id ?? draftID,
                        tasks: store.snapshots(), goals: store.goals(), now: ctx.date)
        }
        .formCard()
    }

    private func timeRow(_ label: String, _ value: Binding<Date>, id: String) -> some View {
        HStack(spacing: 8) {
            Text(label).font(.body.weight(.semibold))
            Spacer(minLength: 4)
            DatePicker(label, selection: value, displayedComponents: .date)
                .labelsHidden()
            DatePicker(label, selection: value, displayedComponents: .hourAndMinute)
                .labelsHidden()
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(id)
    }

    private var softCard: some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text("Примерно когда").font(.body.weight(.semibold))
                Text("Бэклог не пинает. С периодом задача видна в «Плане».")
                    .font(.caption).foregroundStyle(Theme.secondaryText)
            }
            Spacer(minLength: 8)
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
            .labelsHidden()
            .accessibilityIdentifier("softPicker")
        }
        .formCard()
    }

    // MARK: цель

    /// Цели в выборе: активные + уже выбранная (даже если она выполнена)
    private var goalOptions: [GoalSnapshot] {
        store.goals().filter { !$0.isCompleted || $0.id == goalID }
    }

    @ViewBuilder private var goalCard: some View {
        let options = goalOptions
        if !options.isEmpty || goalID != nil {
            let goal = options.first { $0.id == goalID }
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    Circle().fill(goal?.displayColor.color ?? Theme.secondaryText.opacity(0.4)).frame(width: 10, height: 10)
                    Text(goal?.title ?? "Без цели").font(.body.weight(.bold)).lineLimit(2)
                    Spacer(minLength: 4)
                    Menu {
                        Picker("Цель", selection: $goalID) {
                            Text("Без цели").tag(UUID?.none)
                            ForEach(options) { g in Text(g.title).tag(Optional(g.id)) }
                        }
                    } label: {
                        Text(goal == nil ? "выбрать ›" : "сменить ›").font(.subheadline).foregroundStyle(Theme.secondaryText)
                    }
                    .accessibilityIdentifier("goalPicker")
                }
                if let goal {
                    StageProgressBar(total: goal.stages.count, closed: goal.closedCount, color: goal.displayColor.color, height: 6)
                    Menu {
                        Picker("Этап", selection: $stageID) {
                            Text("Без этапа").tag(UUID?.none)
                            ForEach(Array(goal.stages.enumerated()), id: \.element.id) { i, st in
                                Text("\(i + 1) · \(st.title)").tag(Optional(st.id))
                            }
                        }
                    } label: {
                        HStack(spacing: 4) {
                            Text(stageLine(goal)).font(.subheadline).foregroundStyle(Color(white: 0.8))
                                .multilineTextAlignment(.leading)
                            Image(systemName: "chevron.up.chevron.down").font(.caption2).foregroundStyle(Theme.secondaryText)
                        }
                    }
                    .accessibilityIdentifier("stagePicker")
                }
            }
            .formCard()
            .onChange(of: goalID) { old, new in
                guard old != new else { return }
                stageID = new.flatMap { id in store.goal(id)?.currentStage?.id }
            }
        }
    }

    private func stageLine(_ g: GoalSnapshot) -> String {
        guard let id = stageID, let n = g.number(of: id) else { return "Без этапа" }
        let st = g.stages[n - 1]
        let mark = st.id == g.currentStage?.id ? " — текущий" : (st.isClosed ? " — закрыт" : "")
        return "Этап \(n) · \(st.title)\(mark)"
    }

    // MARK: описание, чек-лист, итог

    private var notesCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                cardHeader("ОПИСАНИЕ")
                Spacer()
                if !notes.isEmpty {
                    Button(editingNotes ? "Готово" : "Изменить") {
                        editingNotes.toggle()
                        notesFocused = editingNotes
                    }
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Theme.accent)
                    .accessibilityIdentifier("editNotes")
                }
            }
            if editingNotes || notes.isEmpty {
                TextField("Можно со ссылками и Markdown: **жирный**, списки «- »", text: $notes, axis: .vertical)
                    .lineLimit(1...14)
                    .font(.subheadline)
                    .focused($notesFocused)
                    // пустое описание: поле видно без «Изменить». Без этого после первой буквы
                    // описание переставало быть пустым, поле подменялось текстом и клавиатура закрывалась
                    .onChange(of: notesFocused) { _, focused in if focused { editingNotes = true } }
                    .accessibilityIdentifier("notesField")
            } else {
                // без тапа по тексту: иначе тап по ссылке открывал бы правку, а не ссылку
                NotesText(text: notes)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            let links = Links.find(in: notes)
            if !links.isEmpty {
                ForEach(Array(links.enumerated()), id: \.offset) { _, url in
                    Link(destination: url) {
                        Label(Links.short(url), systemImage: "arrow.up.right.square")
                            .font(.subheadline)
                    }
                    .tint(Theme.todo)
                    .accessibilityIdentifier("noteLink")
                }
            }
        }
        .formCard()
    }

    private var checklistCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            cardHeader(checklist.isEmpty ? "ЧЕК-ЛИСТ" : "ЧЕК-ЛИСТ · \(checklist.filter(\.done).count) из \(checklist.count)")
            ForEach(checklist) { item in
                HStack(spacing: 10) {
                    Button { update(item.id) { $0.done.toggle() } } label: {
                        Image(systemName: item.done ? "checkmark.circle.fill" : "circle")
                            .foregroundStyle(item.done ? Theme.done : Theme.secondaryText)
                    }
                    .buttonStyle(.plain)
                    TextField("Пункт", text: Binding(
                        get: { checklist.first { $0.id == item.id }?.text ?? "" },
                        set: { v in update(item.id) { $0.text = v } }), axis: .vertical)
                        .font(.subheadline)
                        .accessibilityIdentifier("checkText")
                    Button { checklist.removeAll { $0.id == item.id } } label: {
                        Image(systemName: "xmark").font(.caption.weight(.bold)).foregroundStyle(Theme.secondaryText)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Удалить пункт")
                }
            }
            Button {
                checklist.append(CheckItem(text: ""))
            } label: {
                Label("Добавить пункт", systemImage: "plus").font(.subheadline.weight(.semibold))
            }
            .buttonStyle(.plain)
            .foregroundStyle(Theme.accent)
            .accessibilityIdentifier("addCheckItem")
        }
        .formCard()
    }

    private var resultCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            cardHeader("ИТОГ")
            TextField("Что получилось", text: $result, axis: .vertical)
                .lineLimit(1...8)
                .font(.subheadline)
                .accessibilityIdentifier("resultFormField")
        }
        .formCard()
    }

    private func update(_ id: UUID, _ f: (inout CheckItem) -> Void) {
        guard let i = checklist.firstIndex(where: { $0.id == id }) else { return }
        f(&checklist[i])
    }

    private func cardHeader(_ text: String) -> some View {
        Text(text).font(.caption.weight(.bold)).tracking(0.6).foregroundStyle(Theme.secondaryText)
    }

    // MARK: сохранение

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
        t.checklist = checklist
            .map { CheckItem(id: $0.id, text: $0.text.trimmingCharacters(in: .whitespacesAndNewlines), done: $0.done) }
            .filter { !$0.text.isEmpty }
        t.result = result.trimmingCharacters(in: .whitespacesAndNewlines)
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

private extension View {
    /// Карточка формы — сплошная, как карточки задач
    func formCard() -> some View {
        padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color(white: 0.09), in: RoundedRectangle(cornerRadius: 22, style: .continuous))
    }
}
