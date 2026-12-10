import Foundation

/// Срок действия подписи: Sideloadly кладёт в приложение embedded.mobileprovision,
/// внутри — plist с ExpirationDate. Бесплатный Apple ID даёт 7 дней.
enum Signing {
    static func expirationDate(bundle: Bundle = .main) -> Date? {
        guard let url = bundle.url(forResource: "embedded", withExtension: "mobileprovision"),
              let data = try? Data(contentsOf: url) else { return nil }
        return expirationDate(fromProvision: data)
    }

    /// Профиль — подписанный CMS-контейнер; plist внутри лежит открытым текстом
    static func expirationDate(fromProvision data: Data) -> Date? {
        guard let start = data.range(of: Data("<?xml".utf8)),
              let end = data.range(of: Data("</plist>".utf8), in: start.lowerBound..<data.endIndex) else { return nil }
        let plistData = data.subdata(in: start.lowerBound..<end.upperBound)
        guard let plist = try? PropertyListSerialization.propertyList(from: plistData, format: nil) as? [String: Any] else { return nil }
        return plist["ExpirationDate"] as? Date
    }

    static func daysLeft(until expiry: Date, now: Date = .now, _ cal: Calendar = RitmCalendar.calendar) -> Int {
        cal.dateComponents([.day], from: cal.startOfDay(for: now), to: cal.startOfDay(for: expiry)).day ?? 0
    }

    /// Плашку в приложении показываем за 2 дня до конца и позже
    static func shouldWarn(_ expiry: Date, now: Date = .now, _ cal: Calendar = RitmCalendar.calendar) -> Bool {
        daysLeft(until: expiry, now: now, cal) <= 2
    }

    /// Напоминание: за сутки до истечения в 10:00. nil — если это время уже прошло.
    static func reminderDate(for expiry: Date, now: Date = .now, _ cal: Calendar = RitmCalendar.calendar) -> Date? {
        guard let dayBefore = cal.date(byAdding: .day, value: -1, to: cal.startOfDay(for: expiry)),
              let at = cal.date(bySettingHour: 10, minute: 0, second: 0, of: dayBefore) else { return nil }
        return at > now ? at : nil
    }
}
