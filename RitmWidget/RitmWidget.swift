import WidgetKit
import SwiftUI

// Тестовый виджет: проверяем, что после Sideloadly виджет видит данные приложения через общую папку.

struct RitmEntry: TimelineEntry {
    let date: Date
    let snapshot: WidgetSnapshot?
    let containerOK: Bool
}

struct RitmProvider: TimelineProvider {
    func placeholder(in context: Context) -> RitmEntry {
        RitmEntry(date: .now, snapshot: WidgetSnapshot(currentTitle: "Дописать спецификацию", currentDue: .now.addingTimeInterval(1800),
                                                       nextTitle: "Созвон", nextStart: .now.addingTimeInterval(3600), writtenAt: .now),
                  containerOK: true)
    }

    func getSnapshot(in context: Context, completion: @escaping (RitmEntry) -> Void) {
        completion(context.isPreview ? placeholder(in: context) : entry())
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<RitmEntry>) -> Void) {
        completion(Timeline(entries: [entry()], policy: .after(.now.addingTimeInterval(15 * 60))))
    }

    private func entry() -> RitmEntry {
        RitmEntry(date: .now, snapshot: WidgetShared.read(), containerOK: WidgetShared.containerAvailable)
    }
}

struct RitmWidgetView: View {
    let entry: RitmEntry
    private let accent = Color(red: 1.0, green: 0.62, blue: 0.23)
    private let secondary = Color(white: 0.62)

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("РИТМ · тест виджета").font(.caption2.weight(.bold)).foregroundStyle(accent)
                Spacer()
                Text(entry.containerOK ? "общая папка ✓" : "общая папка ✗")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(entry.containerOK ? .green : .red)
            }
            if !entry.containerOK {
                Text("Виджет не видит данные приложения").font(.headline)
                Text("Подпись без App Group — виджет так не сделать").font(.caption).foregroundStyle(secondary)
            } else if let s = entry.snapshot {
                Text(s.currentTitle ?? "Ничего не в работе").font(.headline).lineLimit(2)
                if let due = s.currentDue {
                    HStack(spacing: 4) {
                        Text(due < .now ? "просрочено" : "до дедлайна")
                        Text(due, style: .relative)
                    }
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(due < .now ? .red : secondary)
                }
                Spacer(minLength: 0)
                if let next = s.nextTitle {
                    Text("Дальше: \(next)" + (s.nextStart.map { " · " + $0.formatted(date: .omitted, time: .shortened) } ?? ""))
                        .font(.caption).foregroundStyle(secondary).lineLimit(1)
                }
                Text("данные от " + s.writtenAt.formatted(date: .omitted, time: .shortened))
                    .font(.caption2).foregroundStyle(secondary)
            } else {
                Text("Папка есть, данных нет").font(.headline)
                Text("Открой «Ритм» один раз — он запишет текущую задачу").font(.caption).foregroundStyle(secondary)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .environment(\.locale, Locale(identifier: "ru_RU"))
    }
}

struct RitmNowWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: WidgetShared.kind, provider: RitmProvider()) { entry in
            RitmWidgetView(entry: entry)
                .containerBackground(Color(red: 0.05, green: 0.055, blue: 0.067), for: .widget)
        }
        .configurationDisplayName("Ритм — сейчас")
        .description("Тест: видит ли виджет задачи приложения")
        .supportedFamilies([.systemMedium])
    }
}

@main
struct RitmWidgetBundle: WidgetBundle {
    var body: some Widget { RitmNowWidget() }
}
