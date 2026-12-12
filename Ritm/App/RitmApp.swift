import SwiftUI
import SwiftData

/// Параметры запуска для UI-тестов и скриншотов в CI:
///   -uitest     — база только в памяти, уведомления выключены
///   -demo       — загрузить демо-задачи
///   -screen X   — now | backlog | done | week | month | finance | finops | finsave | finadd | more | form
enum LaunchArgs {
    static let args = ProcessInfo.processInfo.arguments
    static var isUITest: Bool { args.contains("-uitest") }
    static var demo: Bool { args.contains("-demo") }
    static var screen: String? {
        guard let i = args.firstIndex(of: "-screen"), i + 1 < args.count else { return nil }
        return args[i + 1]
    }
}

/// Общие объекты приложения. Создаются один раз — и при обычном запуске,
/// и когда iOS будит приложение в фоне ради кнопки в уведомлении.
@MainActor
final class AppEnv {
    static let shared = AppEnv()

    let container: ModelContainer
    let store: TaskStore
    let finance: FinanceStore

    private init() {
        do {
            container = try Persistence.makeContainer(inMemory: LaunchArgs.isUITest)
        } catch {
            fatalError("База не открылась: \(error)")
        }
        store = TaskStore(context: container.mainContext)
        finance = FinanceStore(context: container.mainContext)
        let notifications = NotificationManager.shared
        notifications.enabled = !LaunchArgs.isUITest
        notifications.store = store
        let live = LiveActivityManager.shared
        live.enabled = !LaunchArgs.isUITest
        store.onChange = { [weak store] tasks in
            notifications.reschedule(tasks)
            live.sync(tasks, goals: store?.goals() ?? [])
        }
        if LaunchArgs.demo {
            DemoData.seed(store)
            DemoData.seedFinance(finance)
        }
    }
}

@main
struct RitmApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(AppEnv.shared.store)
                .environmentObject(AppEnv.shared.finance)
                .environmentObject(NotificationManager.shared)
                .modelContainer(AppEnv.shared.container)
                .preferredColorScheme(.dark)
                .tint(Theme.accent)
                // даты и время всегда по-русски и в 24-часовом формате, даже если язык телефона другой
                .environment(\.locale, Locale(identifier: "ru_RU"))
        }
    }
}

/// Демо-задачи для скриншотов, UI-тестов и первого знакомства. Время — относительно «сейчас».
enum DemoData {
    @MainActor
    static func seed(_ store: TaskStore, now: Date = .now) {
        let cal = RitmCalendar.calendar
        let m: (Double) -> Date = { now.addingTimeInterval($0 * 60) }
        let day: (Int, Int, Int) -> Date = { d, h, min in
            let base = cal.date(byAdding: .day, value: d, to: cal.startOfDay(for: now))!
            return cal.date(bySettingHour: h, minute: min, second: 0, of: base)!
        }
        let tasks: [TaskSnapshot] = [
            TaskSnapshot(title: "Разобрать почту за неделю", status: .doing,
                         startAt: m(-60), dueAt: m(-23), takenAt: m(-50), createdAt: m(-300),
                         checklist: [CheckItem(text: "Входящие от заказчика", done: true), CheckItem(text: "Рассылки — отписаться"),
                                     CheckItem(text: "Ответить по счёту")]),
            TaskSnapshot(title: "Дописать спецификацию по Kafka-потоку", notes: "Топик реализаций, поля из постановки.\n- **ключ** — id реализации\n- схема в *Avro*\nПостановка: https://github.com/Nikita-s-analyst/ritm-ios",
                         status: .todo, startAt: m(-3), dueAt: m(147), createdAt: m(-290)),
            TaskSnapshot(title: "Созвон с 1С-аналитиком", status: .todo, startAt: m(180), dueAt: m(210), createdAt: m(-280)),
            TaskSnapshot(title: "Оплатить интернет", status: .todo, startAt: day(1, 10, 0), dueAt: day(1, 10, 15), createdAt: m(-270)),
            TaskSnapshot(title: "Тренировка: тяжёлая неделя", status: .todo, startAt: day(2, 19, 0), dueAt: day(2, 20, 30), createdAt: m(-260)),
            TaskSnapshot(title: "Сдать отчёт заказчику", status: .todo, startAt: day(4, 12, 0), dueAt: day(4, 14, 0), createdAt: m(-250)),
            TaskSnapshot(title: "Записаться к стоматологу", status: .backlog, soft: .week(containing: now), createdAt: m(-240)),
            TaskSnapshot(title: "Купить подарки к Новому году", status: .backlog,
                         soft: .week(containing: cal.date(byAdding: .day, value: 7, to: now)!), createdAt: m(-230)),
            TaskSnapshot(title: "Выбрать курс английского", status: .backlog, soft: .month(containing: now), createdAt: m(-220)),
            TaskSnapshot(title: "Разобраться со SwiftData", status: .backlog, createdAt: m(-210)),
            TaskSnapshot(title: "Сделать бэкап фитнес-трекера", status: .done, startAt: m(-240), dueAt: m(-200),
                         takenAt: m(-235), completedAt: m(-180), createdAt: m(-400), result: "Бэкап в iCloud Drive, 42 МБ"),
            TaskSnapshot(title: "Переподписать приложения", status: .done, startAt: m(-1900), dueAt: m(-1880),
                         takenAt: m(-1895), completedAt: m(-1870), createdAt: m(-2000))
        ]
        let ritm = GoalSnapshot(title: "Запустить «Ритм» 1.0", notes: "Свой трекер, которым реально пользуюсь каждый день", stages: [
            StageSnapshot(title: "Пинки работают на телефоне", condition: "Тестовая задача пинает каждую минуту, кнопки в уведомлении меняют статус", closedAt: m(-4000)),
            StageSnapshot(title: "Задачи живут в «Ритме»", condition: "Неделю все задачи веду только здесь", closedAt: m(-1500)),
            StageSnapshot(title: "Виджет", condition: "На экране блокировки видно текущую задачу"),
            StageSnapshot(title: "Цели и этапы", condition: "Цели заводятся из JSON, задачи привязаны к этапам"),
            StageSnapshot(title: "Месяц без срывов", condition: "30 дней подряд закрываю задачи дня до 23:00")
        ], createdAt: m(-6000), color: .violet)
        let english = GoalSnapshot(title: "Английский до B2", stages: [
            StageSnapshot(title: "Грамматика B1", condition: "Прошёл учебник до конца", closedAt: m(-3000)),
            StageSnapshot(title: "Разговорная практика", condition: "10 созвонов с носителем"),
            StageSnapshot(title: "Пробный тест", condition: "Пробный тест B2 на 70%+"),
            StageSnapshot(title: "Экзамен", condition: "Сертификат на руках")
        ], createdAt: m(-5000), color: .teal)
        let license = GoalSnapshot(title: "Сдать на права", stages: [
            StageSnapshot(title: "Теория", condition: "Сдал внутренний экзамен", closedAt: m(-90000)),
            StageSnapshot(title: "Вождение", condition: "Инструктор допустил", closedAt: m(-70000)),
            StageSnapshot(title: "Экзамен в ГИБДД", condition: "Права на руках", closedAt: m(-55000))
        ], createdAt: m(-150000), completedAt: m(-55000), color: .yellow)
        for g in [ritm, english, license] { _ = try? store.createGoal(g, isDemo: true) }
        let goalTasks: [TaskSnapshot] = [
            TaskSnapshot(title: "Собрать тестовый виджет", status: .todo, startAt: day(1, 12, 0), dueAt: day(1, 13, 0),
                         createdAt: m(-200), goalID: ritm.id, stageID: ritm.stages[2].id),
            TaskSnapshot(title: "Нарисовать макет виджета", status: .done, startAt: m(-300), dueAt: m(-250),
                         takenAt: m(-290), completedAt: m(-240), createdAt: m(-310), goalID: ritm.id, stageID: ritm.stages[2].id),
            TaskSnapshot(title: "Описать формат целей в JSON", status: .backlog, soft: .week(containing: now),
                         createdAt: m(-190), goalID: ritm.id, stageID: ritm.stages[3].id),
            TaskSnapshot(title: "30 минут разговорного", status: .todo, startAt: m(300), dueAt: m(330),
                         createdAt: m(-180), goalID: english.id, stageID: english.stages[1].id)
        ]
        for t in tasks + goalTasks {
            if t.status == .doing {
                store.context.insert(TaskItem(t, isDemo: true))
            } else {
                _ = try? store.create(t, isDemo: true)
            }
        }
        try? store.context.save()
        store.refresh()
    }

    /// Демо-финансы: поступление, траты за месяц, две цели накоплений
    @MainActor
    static func seedFinance(_ fin: FinanceStore, now: Date = .now) {
        let cal = RitmCalendar.calendar
        let cats = Dictionary(fin.categories().map { ($0.name, $0.id) }, uniquingKeysWith: { a, _ in a })
        let day: (Int, Int) -> Date = { d, h in
            let base = cal.date(byAdding: .day, value: -d, to: cal.startOfDay(for: now))!
            return cal.date(bySettingHour: h, minute: 10 * (d % 5), second: 0, of: base)!
        }
        let items: [(TxKind, Int64, String?, Int, Int, String)] = [
            (.income, 165_000, nil, 1, 14, "Заказчик · ноябрь"),
            (.expense, 1_240, "Еда", 0, 19, "Пятёрочка"),
            (.expense, 380, "Транспорт", 0, 9, "Яндекс Go"),
            (.expense, 350, "Еда", 1, 10, "Кофе"),
            (.expense, 399, "Подписки", 2, 0, "Яндекс Плюс"),
            (.expense, 3_891, "Одежда", 2, 18, "Кроссовки"),
            (.expense, 2_600, "Развлечения", 3, 20, "Кино и ужин"),
            (.expense, 1_800, "Здоровье", 4, 12, "Аптека"),
            (.expense, 4_200, "Еда", 5, 18, "Продукты на неделю"),
            (.expense, 700, "Другое", 6, 15, "Подарок")
        ]
        for (kind, rub, cat, d, h, note) in items {
            _ = try? fin.add(Transaction(kind: kind, amount: rub * 100, categoryID: cat.flatMap { cats[$0] },
                                         date: day(d, h), note: note, createdAt: day(d, h)), isDemo: true)
        }
        let car = SavingsGoal(title: "Машина", target: 500_000 * 100,
                              deadline: cal.date(byAdding: .month, value: 12, to: RitmCalendar.startOfMonth(now)),
                              color: 0xA78BFA, createdAt: now.addingTimeInterval(-86400 * 40))
        let cushion = SavingsGoal(title: "Подушка: 3 месяца", target: 150_000 * 100, color: 0x2DD4BF,
                                  createdAt: now.addingTimeInterval(-86400 * 30))
        _ = try? fin.addGoal(car, initial: 20_000 * 100, isDemo: true)
        _ = try? fin.addGoal(cushion, initial: 15_000 * 100, isDemo: true)
    }
}
