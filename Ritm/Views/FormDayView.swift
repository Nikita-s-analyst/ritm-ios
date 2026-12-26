import SwiftUI

/// Шкала дня в форме задачи (макеты J1/J2): тот же вид, что «План → день», но только часы вокруг задачи.
/// Новая задача — оранжевая с обводкой; если налезает на другие — красная, рядом колонкой, и строка снизу.
struct FormDayView: View {
    let start: Date
    let due: Date
    /// id правимой задачи — её саму из базы не рисуем, вместо неё черновик с текущим временем формы
    let draftID: UUID
    let tasks: [TaskSnapshot]
    let goals: [GoalSnapshot]
    let now: Date

    private let hourHeight: CGFloat = 44
    private let labelWidth: CGFloat = 40
    private let cal = RitmCalendar.calendar

    var body: some View {
        let draft = TaskSnapshot(id: draftID, title: "Эта задача", status: .todo, startAt: start, dueAt: due)
        let all = tasks.filter { $0.id != draftID } + [draft]
        let hours = FormDay.window(start: start, due: due)
        let dayStart = cal.startOfDay(for: start)
        let from = dayStart.addingTimeInterval(Double(hours.lowerBound) * 3600)
        let to = dayStart.addingTimeInterval(Double(hours.upperBound) * 3600)
        let blocks = Timeline.layout(day: start, all).filter { $0.end > from && $0.start < to }
        let clashes = FormDay.clashes(start: start, due: due, excluding: draftID, tasks)
        let busy = DayLoad.busy(on: start, all)
        let height = CGFloat(hours.upperBound - hours.lowerBound) * hourHeight + 14
        let showNow = now >= from && now <= to
        let nowY = y(now, from)

        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Text(RitmCalendar.dayTitle(start, now: now)).font(.headline)
                Spacer(minLength: 8)
                Text(busy > 0 ? "\(DayLoad.text(busy)) · \(DayLoad.label(busy))" : "свободно")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(busy >= DayLoad.denseFrom ? Theme.alarm : Theme.secondaryText)
                    .lineLimit(1)
            }
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("formDayHeader")

            GeometryReader { geo in
                let laneWidth = geo.size.width - labelWidth - 8
                ZStack(alignment: .topLeading) {
                    ForEach(Array(hours), id: \.self) { h in
                        let yy = CGFloat(h - hours.lowerBound) * hourHeight
                        HStack(spacing: 8) {
                            Text(String(format: "%02d:00", h % 24))
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(Color(white: 0.45))
                                .frame(width: labelWidth, alignment: .trailing)
                                .opacity(showNow && abs(nowY - yy) < 12 ? 0 : 1)
                            Rectangle().fill(Color.white.opacity(0.06)).frame(height: 1)
                        }
                        .frame(height: 14)
                        .offset(y: yy)
                    }

                    ForEach(blocks, id: \.task.id) { b in
                        let w = laneWidth / CGFloat(b.lanes)
                        let s = max(b.start, from), e = min(b.end, to)
                        let h = max(20, y(e, from) - y(s, from) - 2)
                        Group {
                            if b.task.id == draftID {
                                DraftBlockView(block: b, clash: !clashes.isEmpty, height: h)
                            } else {
                                TimelineBlockView(block: b, color: color(b.task), goal: Theme.goal(b.task.goalID, in: goals), height: h)
                            }
                        }
                        .frame(width: w - 3, height: h)
                        .offset(x: labelWidth + 8 + CGFloat(b.lane) * w, y: y(s, from) + 7)
                    }

                    if showNow {
                        HStack(spacing: 0) {
                            Text(RitmCalendar.hm(now))
                                .font(.caption2.weight(.bold).monospacedDigit())
                                .foregroundStyle(Theme.alarm)
                                .frame(width: labelWidth, alignment: .trailing)
                            Circle().fill(Theme.alarm).frame(width: 10, height: 10).padding(.leading, 2)
                            Rectangle().fill(Theme.alarm).frame(height: 2)
                        }
                        .frame(height: 14)
                        .offset(y: nowY)
                        .allowsHitTesting(false)
                    }
                }
            }
            .frame(height: height)
            .clipped()

            if !clashes.isEmpty {
                Text(clashText(clashes))
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(Theme.alarm)
                    .accessibilityIdentifier("formClash")
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("formDay")
    }

    private func y(_ d: Date, _ from: Date) -> CGFloat {
        CGFloat(d.timeIntervalSince(from) / 3600) * hourHeight
    }

    private func color(_ t: TaskSnapshot) -> Color {
        switch t.status {
        case .done: return Theme.backlog
        case .doing: return Theme.accent
        default: return Theme.taskColor(t, goals: goals)
        }
    }

    private func clashText(_ list: [TaskSnapshot]) -> String {
        let names = list.prefix(3).map { t -> String in
            let time = [t.startAt, t.dueAt].compactMap { $0 }.map { RitmCalendar.hm($0) }.joined(separator: "–")
            return "«\(t.title)» \(time)"
        }
        let more = list.count > 3 ? " и ещё \(list.count - 3)" : ""
        return "Пересекается с " + names.joined(separator: ", ") + more + " · сохранить всё равно можно"
    }
}

/// Блок новой задачи на шкале формы
private struct DraftBlockView: View {
    let block: TimelineBlock
    let clash: Bool
    let height: CGFloat

    var body: some View {
        let color = clash ? Theme.alarm : Theme.accent
        let time = RitmCalendar.hm(block.start) + "–" + RitmCalendar.hm(block.end)
        Group {
            if height >= 38 {
                VStack(alignment: .leading, spacing: 2) {
                    Text(block.task.title).font(.subheadline.weight(.bold)).foregroundStyle(color).lineLimit(1)
                    Text(time).font(.caption2.weight(.semibold).monospacedDigit()).foregroundStyle(color).lineLimit(1)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            } else {
                HStack(spacing: 6) {
                    Text(block.task.title).font(.caption.weight(.bold)).foregroundStyle(color).lineLimit(1)
                    Spacer(minLength: 2)
                    Text(time).font(.caption2.weight(.semibold).monospacedDigit()).foregroundStyle(color).lineLimit(1)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            }
        }
        .padding(.horizontal, 10)
        .background(color.opacity(0.18), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(color, lineWidth: 1.5)
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier(clash ? "draftBlockClash" : "draftBlock")
    }
}
