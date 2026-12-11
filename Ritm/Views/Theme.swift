import SwiftUI

enum Theme {
    static let accent = Color(red: 1.0, green: 0.62, blue: 0.23)       // оранжевый — «в работе»
    static let todo = Color(red: 0.36, green: 0.61, blue: 1.0)          // синий
    static let backlog = Color(red: 0.64, green: 0.66, blue: 0.69)      // серый
    static let done = Color(red: 0.20, green: 0.78, blue: 0.35)         // зелёный
    static let alarm = Color(red: 1.0, green: 0.42, blue: 0.37)         // просрочено
    static let card = Color.white.opacity(0.06)
    static let secondaryText = Color(white: 0.62)

    static func color(_ s: TaskStatus) -> Color {
        switch s {
        case .backlog: return backlog
        case .todo: return todo
        case .doing: return accent
        case .done: return done
        }
    }
}

/// Обычная карточка задачи — сплошная, без стекла (стекло только на элементах управления)
struct CardStyle: ViewModifier {
    var tint: Color? = nil
    func body(content: Content) -> some View {
        content
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background((tint?.opacity(0.13) ?? Theme.card), in: RoundedRectangle(cornerRadius: 22, style: .continuous))
    }
}

extension View {
    func card(tint: Color? = nil) -> some View { modifier(CardStyle(tint: tint)) }

    /// Главная кнопка — стекло с заливкой
    func primaryGlass() -> some View { buttonStyle(.glassProminent) }

    /// Второстепенная кнопка — прозрачное стекло
    func secondaryGlass() -> some View { buttonStyle(.glass) }
}

/// Плашка-статус: «Пора начинать · 3 мин», «Просрочено 23 мин»
struct Chip: View {
    let text: String
    let color: Color
    var body: some View {
        Text(text)
            .font(.caption.weight(.semibold))
            .foregroundStyle(color)
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(color.opacity(0.15), in: Capsule())
    }
}

struct StatusDot: View {
    let status: TaskStatus
    var body: some View {
        Circle().fill(Theme.color(status)).frame(width: 8, height: 8)
    }
}

/// Заголовок секции: «Дальше · 3»
struct SectionHeader: View {
    let title: String
    var trailing: String? = nil
    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title).font(.title3.weight(.bold))
            Spacer()
            if let trailing { Text(trailing).font(.subheadline).foregroundStyle(Theme.secondaryText) }
        }
        .padding(.top, 8)
    }
}

enum Minutes {
    /// «23 мин», «1 ч 5 мин»
    static func text(from a: Date, to b: Date) -> String {
        NagText.minutesText(max(0, Int(b.timeIntervalSince(a) / 60)))
    }
}

/// Описание задачи с кликабельными ссылками
struct NotesText: View {
    let text: String
    var lineLimit: Int? = nil
    var body: some View {
        Text(Links.attributed(text))
            .font(.subheadline)
            .foregroundStyle(Color(white: 0.8))
            .tint(Theme.todo)
            .lineLimit(lineLimit)
            .multilineTextAlignment(.leading)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityIdentifier("notesText")
    }
}
