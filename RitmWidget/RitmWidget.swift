import WidgetKit
import SwiftUI
import ActivityKit
import AppIntents

// Расширение «Ритма»: только Live Activity — плашка задачи в работе.
// Виджет на рабочем столе убран: Sideloadly не даёт общую папку (App Group), без неё он не видит задачи.

private let accent = Color(red: 1.0, green: 0.62, blue: 0.23)
private let alarm = Color(red: 1.0, green: 0.42, blue: 0.37)
private let secondary = Color(white: 0.62)

private func hex(_ v: UInt32) -> Color {
    Color(red: Double((v >> 16) & 0xFF) / 255, green: Double((v >> 8) & 0xFF) / 255, blue: Double(v & 0xFF) / 255)
}

private func hm(_ d: Date) -> String {
    let f = DateFormatter()
    f.locale = Locale(identifier: "ru_RU")
    f.dateFormat = "HH:mm"
    return f.string(from: d)
}

/// Сколько задача уже идёт: тикает сама, без обновлений из приложения
private func elapsed(_ s: RitmActivityAttributes.ContentState) -> Text {
    Text(timerInterval: s.takenAt...s.takenAt.addingTimeInterval(24 * 3600), countsDown: false)
}

/// Вышла за план. Считается в момент отрисовки: красной плашка становится при следующем обновлении
/// (кнопка «Не готово» в уведомлении или открытие приложения) — сама по себе она перерисоваться не может.
private func isOver(_ s: RitmActivityAttributes.ContentState) -> Bool { s.dueAt <= .now }

/// Вторая строка: «47:12 · план до 15:30» или «1:12:05 · сверх плана с 15:30»
private func statusLine(_ s: RitmActivityAttributes.ContentState) -> Text {
    if isOver(s) {
        return (elapsed(s).bold() + Text(" · сверх плана с \(hm(s.dueAt))")).foregroundStyle(alarm)
    }
    return elapsed(s).bold().foregroundStyle(Color.white) + Text(" · план до \(hm(s.dueAt))").foregroundStyle(secondary)
}

/// Кольцо: доля плана, заполняется само; за планом — красное целиком
private struct PlanRing: View {
    let state: RitmActivityAttributes.ContentState
    var size: CGFloat = 48
    var line: CGFloat = 5

    var body: some View {
        ZStack {
            Circle().stroke(Color.white.opacity(0.14), lineWidth: line)
            if isOver(state) {
                Circle().stroke(alarm, lineWidth: line)
            } else {
                ProgressView(timerInterval: state.takenAt...max(state.dueAt, state.takenAt.addingTimeInterval(60)),
                             countsDown: false) {
                    EmptyView()
                } currentValueLabel: {
                    EmptyView()
                }
                .progressViewStyle(.circular)
                .tint(accent)
            }
        }
        .frame(width: size, height: size)
    }
}

private struct DoneButton: View {
    let taskID: String
    var size: CGFloat = 44

    var body: some View {
        Button(intent: CompleteTaskIntent(taskID: taskID)) {
            Image(systemName: "checkmark")
                .font(.system(size: size * 0.42, weight: .bold))
                .foregroundStyle(Color(red: 0.05, green: 0.055, blue: 0.067))
                .frame(width: size, height: size)
                .background(accent, in: Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Готово")
    }
}

/// Вариант В из макетов: кольцо плана, название, время, кнопка ✓
private struct CompactRow: View {
    let context: ActivityViewContext<RitmActivityAttributes>
    var ring: CGFloat = 48

    var body: some View {
        let s = context.state
        HStack(spacing: 12) {
            PlanRing(state: s, size: ring)
            VStack(alignment: .leading, spacing: 3) {
                Text(s.title).font(.headline).foregroundStyle(.white).lineLimit(1)
                statusLine(s).font(.subheadline.monospacedDigit()).lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            DoneButton(taskID: context.attributes.taskID)
        }
    }
}

struct LockScreenView: View {
    let context: ActivityViewContext<RitmActivityAttributes>

    var body: some View {
        CompactRow(context: context)
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
            .activityBackgroundTint(Color(red: 0.05, green: 0.055, blue: 0.067))
            .activitySystemActionForegroundColor(accent)
    }
}

struct RitmLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: RitmActivityAttributes.self) { context in
            LockScreenView(context: context)
                .environment(\.locale, Locale(identifier: "ru_RU"))
        } dynamicIsland: { context in
            let s = context.state
            return DynamicIsland {
                DynamicIslandExpandedRegion(.bottom) {
                    CompactRow(context: context, ring: 44)
                        .padding(.horizontal, 4)
                }
            } compactLeading: {
                PlanRing(state: s, size: 20, line: 3)
            } compactTrailing: {
                elapsed(s)
                    .monospacedDigit()
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(isOver(s) ? alarm : accent)
                    .frame(maxWidth: 52)
            } minimal: {
                PlanRing(state: s, size: 20, line: 3)
            }
            .keylineTint(accent)
        }
    }
}

@main
struct RitmWidgetBundle: WidgetBundle {
    var body: some Widget { RitmLiveActivity() }
}
