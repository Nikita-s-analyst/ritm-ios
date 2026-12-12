import SwiftUI
import SwiftData

enum AppTab: Hashable {
    case now, plan, goals, finance, more

    static var initial: AppTab {
        switch LaunchArgs.screen {
        case "week", "month": return .plan
        case "finance": return .finance
        case "goals", "goal": return .goals
        case "more", "archive", "backlog", "done", "goalsDone": return .more
        default: return .now
        }
    }
}

struct RootView: View {
    @EnvironmentObject private var store: TaskStore
    @EnvironmentObject private var notifications: NotificationManager
    @Environment(\.scenePhase) private var phase
    @State private var tab = AppTab.initial
    @State private var newTask = LaunchArgs.screen == "form"

    var body: some View {
        TabView(selection: $tab) {
            Tab("Сейчас", systemImage: "clock", value: AppTab.now) {
                NowView(newTask: $newTask)
            }
            Tab("План", systemImage: "calendar", value: AppTab.plan) {
                PlanView(newTask: $newTask)
            }
            Tab("Цели", systemImage: "target", value: AppTab.goals) {
                GoalsListView()
            }
            Tab("Финансы", systemImage: "creditcard", value: AppTab.finance) {
                FinanceStubView()
            }
            Tab("Ещё", systemImage: "ellipsis", value: AppTab.more) {
                MoreView()
            }
        }
        .sheet(isPresented: $newTask) {
            TaskFormView(mode: .create)
        }
        .onChange(of: phase) { _, p in
            guard p == .active else { return }
            store.refresh()
            notifications.reschedule(store.snapshots())
            WidgetBridge.publish(store.snapshots())
            // задачу могли взять из уведомления в фоне — плашку запускаем, когда приложение открыто
            LiveActivityManager.shared.sync(store.snapshots(), goals: store.goals())
        }
        .onChange(of: notifications.pendingConflictTaskID) { _, id in
            if id != nil { tab = .now }
        }
        .task {
            await notifications.requestAuthorization()
            notifications.reschedule(store.snapshots())
            LiveActivityManager.shared.sync(store.snapshots(), goals: store.goals())
        }
    }
}

struct FinanceStubView: View {
    var body: some View {
        NavigationStack {
            ContentUnavailableView("Финансы появятся позже", systemImage: "creditcard",
                                   description: Text("Сначала доводим до ума задачи"))
                .navigationTitle("Финансы")
        }
    }
}

/// Кнопка «+» в панели навигации
struct AddTaskButton: View {
    @Binding var newTask: Bool
    var body: some View {
        Button { newTask = true } label: { Image(systemName: "plus") }
            .accessibilityIdentifier("addTask")
            .accessibilityLabel("Новая задача")
    }
}
