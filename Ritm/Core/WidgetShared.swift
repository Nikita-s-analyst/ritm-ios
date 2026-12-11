import Foundation

/// Данные для виджета. Приложение пишет их в общую папку (App Group), виджет читает.
/// Файл входит в оба таргета: приложение и виджет.
struct WidgetSnapshot: Codable, Equatable {
    var currentTitle: String?
    var currentDue: Date?
    var nextTitle: String?
    var nextStart: Date?
    var writtenAt: Date
}

enum WidgetShared {
    static let groupID = "group.dev.nikita.ritm"
    static let key = "widgetSnapshot"
    static let kind = "RitmNow"

    /// nil — общая папка недоступна (подпись без App Group)
    static var containerAvailable: Bool {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: groupID) != nil
    }

    static var defaults: UserDefaults? { UserDefaults(suiteName: groupID) }

    static func read() -> WidgetSnapshot? {
        guard let data = defaults?.data(forKey: key) else { return nil }
        return try? JSONDecoder().decode(WidgetSnapshot.self, from: data)
    }
}
