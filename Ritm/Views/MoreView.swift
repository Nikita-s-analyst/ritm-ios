import SwiftUI
import UniformTypeIdentifiers

struct JSONDocument: FileDocument {
    static var readableContentTypes: [UTType] { [.json] }
    var data: Data
    init(data: Data) { self.data = data }
    init(configuration: ReadConfiguration) throws { data = configuration.file.regularFileContents ?? Data() }
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper { FileWrapper(regularFileWithContents: data) }
}

struct MoreView: View {
    @EnvironmentObject private var store: TaskStore
    @EnvironmentObject private var notifications: NotificationManager
    @State private var importing = false
    @State private var exporting = false
    @State private var exportDoc = JSONDocument(data: Data())
    @State private var pendingReplace: ImportPlan?
    @State private var message: String?
    @State private var copied = false
    @State private var copiedJSON = false
    @AppStorage(LiveActivityManager.enabledKey) private var liveEnabled = true
    /// NavigationPath, а не [String]: отсюда открываются и разделы (строки), и цели (UUID)
    @State private var path: NavigationPath = {
        var p = NavigationPath()
        if let s = LaunchArgs.screen, ["archive", "backlog", "done", "goalsDone"].contains(s) { p.append(s) }
        return p
    }()

    var body: some View {
        NavigationStack(path: $path) {
            List {
                Section {
                    Button("Импорт из JSON") { importing = true }
                        .accessibilityIdentifier("importButton")
                    HStack {
                        Text("Импорт из буфера")
                        Spacer()
                        // PasteButton — без системного вопроса «Разрешить вставку?» при каждом импорте
                        PasteButton(payloadType: String.self) { strings in
                            guard let text = strings.first else { return }
                            Task { @MainActor in importText(text) }
                        }
                        .labelStyle(.titleOnly)
                        .buttonBorderShape(.capsule)
                        .accessibilityIdentifier("pasteJSON")
                    }
                    Button("Экспорт в JSON") { startExport() }
                        .accessibilityIdentifier("exportButton")
                    Button(copiedJSON ? "JSON скопирован" : "Скопировать JSON") { copyExport() }
                        .accessibilityIdentifier("copyJSON")
                    Button(copied ? "Скопировано" : "Скопировать инструкцию для Claude") {
                        UIPasteboard.general.string = ImportInstruction.text()
                        copied = true
                    }
                    .accessibilityIdentifier("copyInstruction")
                } header: {
                    Text("Импорт и экспорт")
                } footer: {
                    Text("Инструкцию вставь в чат с Claude, допиши список задач — получишь JSON. Скопируй ответ Claude целиком и нажми «Вставить». Экспорт заодно служит бэкапом.")
                }

                Section("Задачи и цели") {
                    NavigationLink(value: "backlog") {
                        LabeledContent("Бэклог", value: "\(counts.backlog)")
                    }
                    .accessibilityIdentifier("backlogLink")
                    NavigationLink(value: "done") {
                        LabeledContent("Готово за сутки", value: "\(counts.done)")
                    }
                    .accessibilityIdentifier("doneLink")
                    NavigationLink("Архив задач", value: "archive").accessibilityIdentifier("archiveLink")
                    NavigationLink(value: "goalsDone") {
                        LabeledContent("Выполненные цели", value: "\(store.goals().filter(\.isCompleted).count)")
                    }
                    .accessibilityIdentifier("goalsDoneLink")
                    if store.hasDemo {
                        Button("Удалить демо-задачи", role: .destructive) { store.removeDemo() }
                            .accessibilityIdentifier("removeDemo")
                    }
                }

                Section {
                    LabeledContent("Уведомления", value: notifications.diagnostics.authorization)
                    LabeledContent("Time Sensitive", value: notifications.diagnostics.timeSensitive)
                    LabeledContent("Запланировано", value: "\(notifications.diagnostics.pending)")
                        .accessibilityIdentifier("pendingCount")
                    if let next = notifications.diagnostics.nextFire {
                        LabeledContent("Ближайшее", value: RitmCalendar.relative(next))
                    }
                    LabeledContent("Пинков в плане", value: "\(notifications.lastPlanned.count)")
                        .accessibilityIdentifier("plannedCount")
                    Button("Тестовая задача: начать через минуту") { createTestTask() }
                        .accessibilityIdentifier("testTask")
                    Button("Открыть настройки уведомлений") {
                        if let url = URL(string: UIApplication.openNotificationSettingsURLString) { UIApplication.shared.open(url) }
                    }
                } header: {
                    Text("Пинки")
                } footer: {
                    Text("Тестовая задача начнёт пинать через минуту, а через 3 минуты — уже как просроченная, если взять её в работу. Заблокируй телефон и проверь часы.")
                }

                Section {
                    Toggle("Live Activity", isOn: $liveEnabled)
                        .tint(Theme.accent)
                        .accessibilityIdentifier("liveActivityToggle")
                        .onChange(of: liveEnabled) { _, _ in
                            LiveActivityManager.shared.sync(store.snapshots(), goals: store.goals())
                        }
                    LabeledContent("Статус", value: LiveActivityManager.shared.statusText)
                        .accessibilityIdentifier("liveActivityStatus")
                } header: {
                    Text("Экран блокировки")
                } footer: {
                    Text("Задача в работе на экране блокировки и в Dynamic Island (сборка Ritm-live.ipa). Выключишь — текущая плашка пропадёт сразу, новые не появятся. Уведомления это не трогает.")
                }

                Section("Подпись") {
                    if let expiry = Signing.expirationDate() {
                        LabeledContent("Действует до", value: RitmCalendar.relative(expiry))
                        LabeledContent("Осталось", value: "\(max(0, Signing.daysLeft(until: expiry))) дн.")
                    } else {
                        Text("Профиль подписи не найден — так бывает в симуляторе").foregroundStyle(Theme.secondaryText)
                    }
                }

                Section {
                    LabeledContent("Версия", value: version)
                }
            }
            .navigationTitle("Ещё")
            .navigationDestination(for: String.self) { route in
                switch route {
                case "backlog": BacklogView()
                case "done": DoneView()
                case "goalsDone": CompletedGoalsView()
                default: ArchiveView()
                }
            }
            .task { await notifications.refreshDiagnostics() }
            .refreshable { await notifications.refreshDiagnostics() }
        }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.json]) { result in
            handleImport(result)
        }
        .fileExporter(isPresented: $exporting, document: exportDoc, contentType: .json,
                      defaultFilename: "Ритм " + Date.now.formatted(.iso8601.year().month().day())) { result in
            if case .failure(let e) = result { message = "Экспорт не удался: \(e.localizedDescription)" }
        }
        .confirmationDialog("Заменить все задачи?", isPresented: Binding(get: { pendingReplace != nil }, set: { if !$0 { pendingReplace = nil } }),
                            titleVisibility: .visible, presenting: pendingReplace) { plan in
            Button("Заменить: \(plan.upserts.count) задач", role: .destructive) {
                store.apply(plan)
                message = "Задачи заменены: \(plan.upserts.count)"
            }
        } message: { _ in
            Text("Режим replace: текущие задачи удалятся. Сначала сделай экспорт, если нужен бэкап.")
        }
        .alert("Импорт", isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) {
            Button("Ок", role: .cancel) {}
        } message: { Text(message ?? "") }
    }

    private var counts: (backlog: Int, done: Int) {
        let all = store.snapshots()
        return (all.filter { $0.status == .backlog }.count,
                all.filter { $0.status == .done && !$0.isArchived() }.count)
    }

    private var version: String {
        let v = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?"
        let b = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "?"
        return "\(v) (\(b))"
    }

    private func startExport() {
        do {
            exportDoc = JSONDocument(data: try TaskExporter.export(store.snapshots(), goals: store.goals()))
            exporting = true
        } catch {
            message = "Экспорт не удался: \(error.localizedDescription)"
        }
    }

    private func handleImport(_ result: Result<URL, Error>) {
        switch result {
        case .failure(let e):
            message = e.localizedDescription
        case .success(let url):
            let access = url.startAccessingSecurityScopedResource()
            defer { if access { url.stopAccessingSecurityScopedResource() } }
            guard let data = try? Data(contentsOf: url) else { message = "Не удалось прочитать файл"; return }
            importData(data)
        }
    }

    private func importText(_ text: String) {
        guard let data = TaskImporter.extractJSON(text) else {
            message = "В буфере нет JSON — скопируй ответ Claude целиком"
            return
        }
        importData(data)
    }

    private func copyExport() {
        do {
            let data = try TaskExporter.export(store.snapshots(), goals: store.goals())
            UIPasteboard.general.string = String(decoding: data, as: UTF8.self)
            copiedJSON = true
        } catch {
            message = "Экспорт не удался: \(error.localizedDescription)"
        }
    }

    private func importData(_ data: Data) {
        switch TaskImporter.plan(data, existing: store.snapshots(), existingGoals: store.goals()) {
        case .failure(let f):
            message = "Ничего не импортировано:\n" + f.messages.prefix(15).joined(separator: "\n")
                + (f.messages.count > 15 ? "\n…и ещё \(f.messages.count - 15)" : "")
        case .success(let plan):
            if plan.mode == .replace {
                pendingReplace = plan
            } else {
                store.apply(plan)
                message = "Задач добавлено: \(plan.newCount), обновлено: \(plan.updatedCount)"
                    + (plan.goals.isEmpty ? "" : "\nЦелей добавлено: \(plan.newGoals), обновлено: \(plan.updatedGoals)")
            }
        }
    }

    private func createTestTask() {
        let start = NagPlanner.ceilMinute(Date.now.addingTimeInterval(60))
        do {
            try store.create(TaskSnapshot(title: "Тестовая задача", notes: "Проверка пинков — удали после теста",
                                          status: .todo, startAt: start, dueAt: start.addingTimeInterval(3 * 60)))
            message = "Создана: пинки начнутся в \(RitmCalendar.hm(start))"
        } catch {
            message = error.localizedDescription
        }
    }
}
