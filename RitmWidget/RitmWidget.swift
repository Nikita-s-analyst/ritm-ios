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

/// Оставшееся время: обратный отсчёт до дедлайна (после него — 0:00, плашка краснеет при следующем обновлении)
private struct Remaining: View {
    let state: RitmActivityAttributes.ContentState
    var body: some View {
        if state.dueAt > .now {
            Text(timerInterval: Date.now...state.dueAt, countsDown: true)
                .monospacedDigit()
        } else {
            Text("время вышло").foregroundStyle(alarm)
        }
    }
}

struct LockScreenView: View {
    let context: ActivityViewContext<RitmActivityAttributes>

    var body: some View {
        let s = context.state
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Text("В РАБОТЕ").font(.caption2.weight(.bold)).foregroundStyle(accent)
                if let g = s.goalLabel {
                    Text(g).font(.caption2.weight(.semibold)).lineLimit(1)
                        .foregroundStyle(s.goalColor.map(hex) ?? secondary)
                }
                Spacer()
                Remaining(state: s).font(.headline).foregroundStyle(.white)
            }
            Text(s.title).font(.headline).foregroundStyle(.white).lineLimit(2)
            ProgressView(timerInterval: s.takenAt...max(s.dueAt, s.takenAt.addingTimeInterval(60)), countsDown: false) {
                EmptyView()
            } currentValueLabel: {
                EmptyView()
            }
            .tint(accent)
            HStack {
                Text("до \(hm(s.dueAt))" + (s.total > 0 ? " · чек-лист \(s.checked)/\(s.total)" : ""))
                    .font(.caption).foregroundStyle(secondary)
                Spacer()
                Button(intent: CompleteTaskIntent(taskID: context.attributes.taskID)) {
                    Text("Готово").font(.subheadline.weight(.bold)).padding(.horizontal, 6)
                }
                .tint(accent)
                .buttonStyle(.borderedProminent)
            }
        }
        .padding(16)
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
                DynamicIslandExpandedRegion(.leading) {
                    Image(systemName: "timer").foregroundStyle(accent).padding(.leading, 4)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    Remaining(state: s).font(.headline).padding(.trailing, 4)
                }
                DynamicIslandExpandedRegion(.center) {
                    Text(s.title).font(.headline).lineLimit(1)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    HStack {
                        Text("до \(hm(s.dueAt))").font(.caption).foregroundStyle(secondary)
                        Spacer()
                        Button(intent: CompleteTaskIntent(taskID: context.attributes.taskID)) {
                            Text("Готово").font(.subheadline.weight(.bold))
                        }
                        .tint(accent)
                        .buttonStyle(.borderedProminent)
                    }
                }
            } compactLeading: {
                Image(systemName: "timer").foregroundStyle(accent)
            } compactTrailing: {
                Remaining(state: s).frame(maxWidth: 52).font(.caption.weight(.semibold))
            } minimal: {
                Image(systemName: "timer").foregroundStyle(accent)
            }
            .keylineTint(accent)
        }
    }
}

@main
struct RitmWidgetBundle: WidgetBundle {
    var body: some Widget { RitmLiveActivity() }
}
