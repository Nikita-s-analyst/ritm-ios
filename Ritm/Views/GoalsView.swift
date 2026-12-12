import SwiftUI

// Цели и этапы. Экраны не завязаны на вкладку: GoalsListView и GoalDetailView можно встроить
// в любую навигацию, когда будем переделывать интерфейс.

/// Полоска прогресса из сегментов — один сегмент на этап
struct StageProgressBar: View {
    let total: Int
    let closed: Int
    var color: Color = Theme.accent
    var height: CGFloat = 8
    var body: some View {
        HStack(spacing: 4) {
            ForEach(0..<max(total, 1), id: \.self) { i in
                Capsule()
                    .fill(i < closed ? color : (i == closed ? color.opacity(0.35) : Color.white.opacity(0.1)))
                    .frame(height: height)
            }
        }
        .accessibilityElement()
        .accessibilityLabel("Закрыто \(closed) из \(total)")
    }
}

struct GoalCard: View {
    let goal: GoalSnapshot
    let openTasks: Int
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Circle().fill(goal.displayColor.color).frame(width: 10, height: 10)
                Text(goal.title).font(.headline).foregroundStyle(.primary).multilineTextAlignment(.leading)
                Spacer()
                Text("\(goal.closedCount) из \(goal.stages.count)").font(.subheadline.weight(.semibold))
                    .foregroundStyle(goal.isCompleted ? Theme.done : goal.displayColor.color)
            }
            StageProgressBar(total: goal.stages.count, closed: goal.closedCount,
                             color: goal.isCompleted ? Theme.done : goal.displayColor.color)
            HStack {
                if let i = goal.currentIndex {
                    Text("Этап \(i + 1) · \(goal.stages[i].title)").lineLimit(1)
                } else if let done = goal.completedAt {
                    Text("Выполнена " + RitmCalendar.dayMonth(done))
                }
                Spacer()
                if openTasks > 0 { Text(openTasksText) }
            }
            .font(.footnote).foregroundStyle(Theme.secondaryText)
        }
        .card()
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("goalCard")
    }

    private var openTasksText: String {
        let m10 = openTasks % 10, m100 = openTasks % 100
        let w = (m10 == 1 && m100 != 11) ? "открытая задача" : ((2...4).contains(m10) && !(12...14).contains(m100)) ? "открытые задачи" : "открытых задач"
        return "\(openTasks) \(w)"
    }
}

/// Вкладка «Цели»: активные цели с прогрессом
struct GoalsListView: View {
    @EnvironmentObject private var store: TaskStore
    @State private var creating = false
    @State private var path: [UUID] = []

    var body: some View {
        NavigationStack(path: $path) {
            let all = store.goals()
            let active = all.filter { !$0.isCompleted }
            let tasks = store.snapshots()
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    Text("Прогресс = закрытые этапы из всех. Выполненные цели — в «Ещё».")
                        .font(.footnote).foregroundStyle(Theme.secondaryText)
                    if active.isEmpty {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("Целей пока нет").font(.headline)
                            Text("Создай кнопкой «+» или загрузи из JSON в «Ещё»").font(.subheadline).foregroundStyle(Theme.secondaryText)
                        }
                        .card()
                        .accessibilityIdentifier("emptyGoals")
                    }
                    ForEach(active) { g in
                        NavigationLink(value: g.id) {
                            GoalCard(goal: g, openTasks: tasks.filter { $0.goalID == g.id && ($0.status == .todo || $0.status == .doing || $0.status == .backlog) }.count)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 24)
            }
            .navigationTitle("Цели")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button { creating = true } label: { Image(systemName: "plus") }
                        .accessibilityIdentifier("addGoal")
                        .accessibilityLabel("Новая цель")
                }
            }
            .navigationDestination(for: UUID.self) { GoalDetailView(goalID: $0) }
            .onAppear {
                if LaunchArgs.screen == "goal", path.isEmpty, let first = active.first { path = [first.id] }
            }
        }
        .sheet(isPresented: $creating) { GoalFormView(mode: .create) }
    }
}

/// Строка задачи внутри цели
struct GoalTaskLine: View {
    let task: TaskSnapshot
    var body: some View {
        HStack(spacing: 10) {
            StatusDot(status: task.status)
            Text(task.title).font(.subheadline.weight(.semibold))
                .strikethrough(task.status == .done, color: Theme.secondaryText)
                .foregroundStyle(task.status == .done ? Theme.secondaryText : .primary)
                .multilineTextAlignment(.leading)
            Spacer(minLength: 4)
            Text(whenText).font(.caption).foregroundStyle(Theme.secondaryText)
        }
        .padding(.horizontal, 12).padding(.vertical, 10)
        .background(Color.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .contentShape(Rectangle())
    }

    private var whenText: String {
        switch task.status {
        case .todo, .doing: return task.startAt.map { RitmCalendar.relative($0) } ?? ""
        case .backlog: return task.soft?.label() ?? "бэклог"
        case .done: return "готово"
        }
    }
}

/// Цель изнутри: этапы по порядку, текущий раскрыт, задачи под этапами
struct GoalDetailView: View {
    @EnvironmentObject private var store: TaskStore
    let goalID: UUID
    @State private var editingGoal = false
    @State private var editingTask: TaskSnapshot?
    @State private var addingToStage: UUID?
    @State private var confirmClose = false
    @State private var confirmReopen = false
    @State private var error: String?

    var body: some View {
        Group {
            if let g = store.goal(goalID) {
                content(g)
            } else {
                ContentUnavailableView("Цель удалена", systemImage: "target")
            }
        }
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button("Изменить") { editingGoal = true }.accessibilityIdentifier("editGoal")
            }
        }
        .sheet(isPresented: $editingGoal) {
            if let g = store.goal(goalID) { GoalFormView(mode: .edit(g)) }
        }
        .sheet(item: $editingTask) { t in TaskFormView(mode: .edit(t)) }
        .sheet(isPresented: Binding(get: { addingToStage != nil }, set: { if !$0 { addingToStage = nil } })) {
            TaskFormView(mode: .create, goalID: goalID, stageID: addingToStage)
        }
        .alert("Не получилось", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
            Button("Ок", role: .cancel) {}
        } message: { Text(error ?? "") }
    }

    @ViewBuilder
    private func content(_ g: GoalSnapshot) -> some View {
        let tasks = store.tasks(ofGoal: g.id).sorted { order($0) != order($1) ? order($0) < order($1) : TaskOrder.byCreation($0, $1) }
        let noStage = tasks.filter { t in t.stageID == nil || !g.stages.contains { $0.id == t.stageID } }
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                VStack(alignment: .leading, spacing: 6) {
                    Text(g.title).font(.title2.weight(.bold)).accessibilityIdentifier("goalTitle")
                    if !g.notes.isEmpty { Text(NotesMarkdown.render(g.notes)).font(.subheadline).foregroundStyle(Theme.secondaryText).tint(Theme.todo) }
                    StageProgressBar(total: g.stages.count, closed: g.closedCount,
                                     color: g.isCompleted ? Theme.done : g.displayColor.color, height: 10)
                        .padding(.top, 8)
                    HStack {
                        Text("Закрыто \(g.closedCount) из \(g.stages.count)").accessibilityIdentifier("goalProgressText")
                        Spacer()
                        Text("\(Int((g.progress * 100).rounded()))%")
                    }
                    .font(.footnote).foregroundStyle(Theme.secondaryText)
                }

                if let done = g.completedAt {
                    HStack(spacing: 10) {
                        Image(systemName: "checkmark.seal.fill").foregroundStyle(Theme.done)
                        Text("Цель выполнена " + RitmCalendar.dayMonth(done)).font(.subheadline.weight(.semibold))
                    }
                    .card(tint: Theme.done)
                }

                ForEach(Array(g.stages.enumerated()), id: \.element.id) { i, stage in
                    let stageTasks = tasks.filter { $0.stageID == stage.id }
                    if i == g.currentIndex {
                        currentStage(g, i, stage, stageTasks)
                    } else {
                        otherStage(g, i, stage, stageTasks)
                    }
                }

                if !noStage.isEmpty {
                    SectionHeader(title: "Без этапа", trailing: "\(noStage.count)")
                    ForEach(noStage) { t in GoalTaskLine(task: t).onTapGesture { editingTask = t } }
                }
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 24)
        }
        .confirmationDialog("Закрыть этап «\(g.currentStage?.title ?? "")»?", isPresented: $confirmClose, titleVisibility: .visible) {
            Button("Закрыть этап") { run { try store.closeStage(g.id) } }.accessibilityIdentifier("confirmClose")
            Button("Отмена", role: .cancel) {}
        } message: {
            Text(g.currentStage.map { $0.condition.isEmpty ? "Условие не задано" : "Условие: " + $0.condition } ?? "")
        }
        .confirmationDialog("Открыть этап обратно?", isPresented: $confirmReopen, titleVisibility: .visible) {
            Button("Открыть") { run { try store.reopenStage(g.id) } }.accessibilityIdentifier("confirmReopen")
            Button("Отмена", role: .cancel) {}
        } message: {
            Text(g.lastClosedIndex.map { "«\(g.stages[$0].title)» снова станет текущим" } ?? "")
        }
    }

    private func currentStage(_ g: GoalSnapshot, _ i: Int, _ stage: StageSnapshot, _ tasks: [TaskSnapshot]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 12) {
                StageBadge(number: i + 1, state: .current)
                VStack(alignment: .leading, spacing: 4) {
                    (Text(stage.title).font(.headline) + Text("  · текущий").font(.caption.weight(.semibold)).foregroundColor(Theme.accent))
                    conditionText(stage)
                }
            }
            ForEach(tasks) { t in GoalTaskLine(task: t).onTapGesture { editingTask = t } }
            HStack(spacing: 8) {
                Button { addingToStage = stage.id } label: {
                    Text("+ Задача в этап").font(.subheadline.weight(.semibold)).frame(maxWidth: .infinity)
                }
                .secondaryGlass().controlSize(.large)
                .accessibilityIdentifier("addStageTask")
                Button { confirmClose = true } label: {
                    Text("Закрыть этап").font(.subheadline.weight(.bold)).frame(maxWidth: .infinity)
                }
                .primaryGlass().controlSize(.large)
                .accessibilityIdentifier("closeStage")
            }
        }
        .card(tint: Theme.accent)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("currentStage")
    }

    private func otherStage(_ g: GoalSnapshot, _ i: Int, _ stage: StageSnapshot, _ tasks: [TaskSnapshot]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 12) {
                StageBadge(number: i + 1, state: stage.isClosed ? .closed : .future)
                VStack(alignment: .leading, spacing: 3) {
                    Text(stage.title).font(.subheadline.weight(.semibold))
                        .foregroundStyle(stage.isClosed ? Theme.secondaryText : .primary)
                    conditionText(stage)
                    if let c = stage.closedAt {
                        Text("Закрыт " + RitmCalendar.dayMonth(c)).font(.caption).foregroundStyle(Theme.done)
                    }
                }
                Spacer(minLength: 0)
                if i == g.lastClosedIndex {
                    Button("Открыть") { confirmReopen = true }
                        .secondaryGlass().font(.caption.weight(.semibold))
                        .accessibilityIdentifier("reopenStage")
                }
            }
            if !tasks.isEmpty {
                DisclosureGroup("Задачи · \(tasks.count)") {
                    VStack(spacing: 6) {
                        ForEach(tasks) { t in GoalTaskLine(task: t).onTapGesture { editingTask = t } }
                    }
                    .padding(.top, 6)
                }
                .font(.caption.weight(.semibold))
                .tint(Theme.secondaryText)
                .padding(.leading, 40)
            }
        }
        .padding(.horizontal, 6).padding(.vertical, 8)
    }

    private func conditionText(_ stage: StageSnapshot) -> some View {
        Group {
            if stage.condition.isEmpty {
                Text("Условие закрытия не задано").foregroundStyle(Theme.secondaryText)
            } else {
                Text("Условие закрытия: ").foregroundColor(Theme.secondaryText) + Text(stage.condition).foregroundColor(Color(white: 0.8))
            }
        }
        .font(.caption)
    }

    private func order(_ t: TaskSnapshot) -> Int {
        switch t.status {
        case .doing: return 0
        case .todo: return 1
        case .backlog: return 2
        case .done: return 3
        }
    }

    private func run(_ f: () throws -> Void) {
        do { try f() } catch { self.error = error.localizedDescription }
    }
}

struct StageBadge: View {
    enum Kind { case closed, current, future }
    let number: Int
    let state: Kind
    var body: some View {
        ZStack {
            Circle().fill(fill)
            if state == .closed {
                Image(systemName: "checkmark").font(.caption.weight(.bold)).foregroundStyle(.black)
            } else {
                Text("\(number)").font(.caption.weight(.bold)).foregroundStyle(state == .current ? Theme.accent : Theme.secondaryText)
            }
        }
        .frame(width: 28, height: 28)
    }
    private var fill: Color {
        switch state {
        case .closed: return Theme.done
        case .current: return Theme.accent.opacity(0.2)
        case .future: return Color.white.opacity(0.08)
        }
    }
}

/// Создание и правка цели с этапами
struct GoalFormView: View {
    enum Mode {
        case create
        case edit(GoalSnapshot)
    }

    @EnvironmentObject private var store: TaskStore
    @Environment(\.dismiss) private var dismiss
    let mode: Mode
    @State private var title: String
    @State private var notes: String
    @State private var stages: [StageSnapshot]
    @State private var error: String?
    @State private var confirmDelete = false
    @State private var confirmDeleteAll = false
    /// nil — автоматический цвет
    @State private var color: GoalColor?

    init(mode: Mode) {
        self.mode = mode
        switch mode {
        case .create:
            _title = State(initialValue: "")
            _notes = State(initialValue: "")
            _stages = State(initialValue: [StageSnapshot(title: "")])
            _color = State(initialValue: nil)
        case .edit(let g):
            _title = State(initialValue: g.title)
            _notes = State(initialValue: g.notes)
            _stages = State(initialValue: g.stages)
            _color = State(initialValue: g.color)
        }
    }

    /// Цвет, который цель получит без выбора: у новой — по временному id не угадать, берём первый
    private var autoColor: GoalColor { existing.map { GoalColor.auto(for: $0.id) } ?? .violet }

    private var goalTaskCount: Int { existing.map { store.taskCount(goal: $0.id) } ?? 0 }

    private var existing: GoalSnapshot? {
        if case .edit(let g) = mode { return g }
        return nil
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Название цели", text: $title, axis: .vertical)
                        .font(.body.weight(.semibold))
                        .accessibilityIdentifier("goalTitleField")
                    TextField("Зачем она тебе (необязательно)", text: $notes, axis: .vertical)
                        .lineLimit(1...4)
                }

                Section {
                    HStack(spacing: 0) {
                        ForEach(GoalColor.allCases, id: \.self) { c in
                            let on = (color ?? autoColor) == c
                            Button { color = c } label: {
                                Circle().fill(c.color)
                                    .frame(width: 30, height: 30)
                                    .overlay { if on { Circle().strokeBorder(.white, lineWidth: 3).padding(-5) } }
                                    .frame(maxWidth: .infinity, minHeight: 44)
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(c.title)
                            .accessibilityAddTraits(on ? .isSelected : [])
                            .accessibilityIdentifier("goalColor-\(c.rawValue)")
                        }
                    }
                } header: {
                    Text("Цвет")
                } footer: {
                    Text("Цветом цели подсвечиваются её задачи на «Сейчас» и на шкале дня в «Плане».")
                }

                Section {
                    ForEach($stages) { $stage in
                        let n = (stages.firstIndex { $0.id == stage.id } ?? 0) + 1
                        VStack(alignment: .leading, spacing: 6) {
                            HStack {
                                Text("Этап \(n)").font(.caption.weight(.bold)).foregroundStyle(Theme.accent)
                                if stage.isClosed { Text("закрыт").font(.caption).foregroundStyle(Theme.done) }
                            }
                            TextField("Название этапа", text: $stage.title, axis: .vertical)
                                .font(.body.weight(.semibold))
                                .accessibilityIdentifier("stageTitle-\(n)")
                            TextField("Условие закрытия", text: $stage.condition, axis: .vertical)
                                .font(.subheadline)
                                .lineLimit(1...4)
                                .accessibilityIdentifier("stageCondition-\(n)")
                        }
                        .padding(.vertical, 4)
                    }
                    .onDelete { stages.remove(atOffsets: $0) }
                    .onMove { stages.move(fromOffsets: $0, toOffset: $1) }
                    Button("Добавить этап") { stages.append(StageSnapshot(title: "")) }
                        .accessibilityIdentifier("addStage")
                } header: {
                    Text("Этапы — по порядку от старта к концу")
                } footer: {
                    Text("Этапы закрываются вручную и строго по порядку. Условие — подсказка себе, когда этап можно считать пройденным. Удалить этап — свайп влево.")
                }

                if let error {
                    Section { Text(error).foregroundStyle(Theme.alarm).accessibilityIdentifier("goalError") }
                }

                if existing != nil {
                    Section {
                        Button("Удалить цель", role: .destructive) { confirmDelete = true }
                            .accessibilityIdentifier("deleteGoal")
                        if goalTaskCount > 0 {
                            Button("Удалить цель вместе с задачами", role: .destructive) { confirmDeleteAll = true }
                                .accessibilityIdentifier("deleteGoalWithTasks")
                        }
                    } footer: {
                        Text(goalTaskCount > 0
                             ? "«Удалить цель» — задачи останутся обычными. «Вместе с задачами» — удалятся и задачи цели (\(goalTaskCount)), включая выполненные."
                             : "У цели нет задач.")
                    }
                }
            }
            .onAppear {
                // новой цели сразу даём цвет, которого ещё нет у активных целей
                guard existing == nil, color == nil else { return }
                let used = Set(store.goals().filter { !$0.isCompleted }.map(\.displayColor))
                color = GoalColor.allCases.first { !used.contains($0) } ?? .violet
            }
            .navigationTitle(existing == nil ? "Новая цель" : "Цель")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Отмена") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Сохранить", action: save).accessibilityIdentifier("saveGoal")
                }
            }
            .confirmationDialog("Удалить цель?", isPresented: $confirmDelete, titleVisibility: .visible) {
                Button("Удалить", role: .destructive) {
                    if let id = existing?.id { store.deleteGoal(id) }
                    dismiss()
                }
            }
            .confirmationDialog("Удалить цель и \(goalTaskCount) \(plural(goalTaskCount, "задачу", "задачи", "задач"))?",
                                isPresented: $confirmDeleteAll, titleVisibility: .visible) {
                Button("Удалить всё", role: .destructive) {
                    if let id = existing?.id { store.deleteGoal(id, withTasks: true) }
                    dismiss()
                }
                .accessibilityIdentifier("confirmDeleteAll")
            } message: {
                Text("Задачи удалятся насовсем, их пинки отменятся. Это не отменить.")
            }
        }
    }

    private func save() {
        var g = existing ?? GoalSnapshot(title: "", stages: [])
        g.title = title
        g.notes = notes.trimmingCharacters(in: .whitespacesAndNewlines)
        g.color = color
        // пустые этапы в конце просто отбрасываем
        var st = stages
        while let last = st.last, last.title.trimmingCharacters(in: .whitespaces).isEmpty, last.condition.isEmpty, st.count > 1 { st.removeLast() }
        g.stages = st
        do {
            if existing == nil { try store.createGoal(g) } else { try store.updateGoal(g) }
            dismiss()
        } catch {
            self.error = error.localizedDescription
        }
    }
}

/// Ещё → Выполненные цели
struct CompletedGoalsView: View {
    @EnvironmentObject private var store: TaskStore
    var body: some View {
        let done = store.goals().filter(\.isCompleted).sorted { ($0.completedAt ?? .distantPast) > ($1.completedAt ?? .distantPast) }
        let tasks = store.snapshots()
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                if done.isEmpty {
                    Text("Пока ни одной — всё впереди").foregroundStyle(Theme.secondaryText).card()
                }
                ForEach(done) { g in
                    NavigationLink(value: g.id) {
                        VStack(alignment: .leading, spacing: 8) {
                            HStack(alignment: .firstTextBaseline) {
                                Text(g.title).font(.headline).foregroundStyle(.primary)
                                Spacer()
                                if let c = g.completedAt {
                                    Text("выполнена " + RitmCalendar.dayMonth(c)).font(.caption.weight(.semibold)).foregroundStyle(Theme.done)
                                }
                            }
                            StageProgressBar(total: g.stages.count, closed: g.closedCount, color: Theme.done, height: 6)
                            Text(summary(g, tasks)).font(.footnote).foregroundStyle(Theme.secondaryText)
                        }
                        .card()
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("completedGoal")
                }
                Text("Цель попадает сюда, когда закрыт последний этап. Открыть этап обратно — и цель вернётся в работу.")
                    .font(.footnote).foregroundStyle(Theme.secondaryText)
            }
            .padding(.horizontal, 16)
        }
        .navigationTitle("Выполненные цели")
        .navigationDestination(for: UUID.self) { GoalDetailView(goalID: $0) }
    }

    private func summary(_ g: GoalSnapshot, _ tasks: [TaskSnapshot]) -> String {
        let n = tasks.filter { $0.goalID == g.id }.count
        var s = "Этапов: \(g.stages.count) · задач: \(n)"
        if let c = g.completedAt {
            let days = max(1, RitmCalendar.calendar.dateComponents([.day], from: g.createdAt, to: c).day ?? 0)
            s += " · \(days) дн."
        }
        return s
    }
}
