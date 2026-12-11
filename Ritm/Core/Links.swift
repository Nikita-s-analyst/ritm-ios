import Foundation

/// Ссылки в описании задачи: находим и делаем кликабельными
enum Links {
    static func find(in text: String) -> [URL] {
        guard !text.isEmpty, let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue) else { return [] }
        let range = NSRange(text.startIndex..., in: text)
        return detector.matches(in: text, range: range).compactMap(\.url).filter { ["http", "https"].contains($0.scheme?.lowercased() ?? "") || $0.scheme == nil }
    }

    /// Текст, где ссылки — настоящие ссылки (SwiftUI Text открывает их по тапу)
    static func attributed(_ text: String) -> AttributedString {
        var out = AttributedString(text)
        guard let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue) else { return out }
        let ns = NSRange(text.startIndex..., in: text)
        for m in detector.matches(in: text, range: ns) {
            guard let url = m.url, let r = Range(m.range, in: text),
                  let lower = AttributedString.Index(r.lowerBound, within: out),
                  let upper = AttributedString.Index(r.upperBound, within: out) else { continue }
            out[lower..<upper].link = url
            out[lower..<upper].underlineStyle = .single
        }
        return out
    }

    /// Короткая подпись ссылки: домен + путь, без схемы
    static func short(_ url: URL) -> String {
        var s = (url.host ?? url.absoluteString).replacingOccurrences(of: "www.", with: "")
        let path = url.path
        if !path.isEmpty && path != "/" { s += path.count > 24 ? String(path.prefix(24)) + "…" : path }
        return s
    }
}
