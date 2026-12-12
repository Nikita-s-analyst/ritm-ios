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

/// Markdown в описании: **жирный**, *курсив*, `код`, [ссылки](url), списки «- », «1. », заголовки «#», чек-боксы «- [ ]».
/// SwiftUI Text умеет только строчную разметку, поэтому строки списков и заголовков разбираем сами.
enum NotesMarkdown {
    static func render(_ text: String) -> AttributedString {
        var out = AttributedString()
        let lines = text.components(separatedBy: "\n")
        for (i, raw) in lines.enumerated() {
            out += renderLine(raw)
            if i < lines.count - 1 { out += AttributedString("\n") }
        }
        return out
    }

    private static func renderLine(_ raw: String) -> AttributedString {
        let indent = raw.prefix { $0 == " " || $0 == "\t" }
        var line = String(raw.dropFirst(indent.count))
        var prefix = ""
        var heading = false
        if line.hasPrefix("- [ ] ") || line.hasPrefix("* [ ] ") {
            prefix = "☐ "; line = String(line.dropFirst(6))
        } else if line.lowercased().hasPrefix("- [x] ") || line.lowercased().hasPrefix("* [x] ") {
            prefix = "☑ "; line = String(line.dropFirst(6))
        } else if line.hasPrefix("- ") || line.hasPrefix("* ") || line.hasPrefix("• ") {
            prefix = "• "; line = String(line.dropFirst(2))
        } else if let dot = line.firstIndex(of: "."), line[..<dot].allSatisfy(\.isNumber), !line[..<dot].isEmpty,
                  line[line.index(after: dot)...].hasPrefix(" ") {
            prefix = String(line[...dot]) + " "
            line = String(line[line.index(dot, offsetBy: 2)...])
        } else if line.hasPrefix("#") {
            let hashes = line.prefix { $0 == "#" }
            if line.dropFirst(hashes.count).hasPrefix(" ") {
                heading = true
                line = String(line.dropFirst(hashes.count + 1))
            }
        }
        var body = (try? AttributedString(markdown: protectURLs(line),
                                          options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)))
            ?? AttributedString(line)
        linkify(&body)
        if heading { body.inlinePresentationIntent = .stronglyEmphasized }
        let lead = indent.isEmpty ? "" : String(repeating: " ", count: min(indent.count, 8))
        return AttributedString(lead + prefix) + body
    }

    /// Подчёркивания и звёздочки внутри адресов — не разметка: экранируем их до разбора
    private static func protectURLs(_ line: String) -> String {
        guard let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue) else { return line }
        var s = line
        let matches = detector.matches(in: line, range: NSRange(line.startIndex..., in: line))
        for m in matches.reversed() {
            guard let r = Range(m.range, in: s) else { continue }
            // уже оформлено как [текст](адрес) — не трогаем
            if r.lowerBound > s.startIndex, s[s.index(before: r.lowerBound)] == "(" { continue }
            let escaped = s[r].replacingOccurrences(of: "_", with: "\\_").replacingOccurrences(of: "*", with: "\\*")
            s.replaceSubrange(r, with: escaped)
        }
        return s
    }

    /// Голые адреса в тексте — тоже ссылки
    private static func linkify(_ a: inout AttributedString) {
        let plain = String(a.characters)
        guard let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue) else { return }
        for m in detector.matches(in: plain, range: NSRange(plain.startIndex..., in: plain)) {
            guard let url = m.url, let r = Range(m.range, in: plain),
                  let lo = AttributedString.Index(r.lowerBound, within: a),
                  let hi = AttributedString.Index(r.upperBound, within: a),
                  a[lo..<hi].runs.allSatisfy({ $0.link == nil }) else { continue }
            a[lo..<hi].link = url
            a[lo..<hi].underlineStyle = .single
        }
    }
}
