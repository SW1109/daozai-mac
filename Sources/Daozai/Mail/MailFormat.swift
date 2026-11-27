import Foundation

/// 邮件正文的轻量排版（对应岛仔 mail_format.rs）：把纯文本拆成标题、段落、列表、引用、分隔线，阅读窗口按块显示。
enum MailFormat {
    enum Kind: Equatable {
        case title, heading, body, bullet, numbered, quote, gap, divider
    }

    struct Line: Equatable {
        var kind: Kind
        var text: String
    }

    private static let bulletMarks: [String] = ["• ", "· ", "- ", "* ", "● ", "○ ", "■ ", "□ ", "◆ ", "▪ ", "– "]

    static func lines(_ text: String) -> [Line] {
        var out: [Line] = []
        let rows = text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
            .components(separatedBy: "\n")
        var lastWasGap = true
        for raw in rows {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.isEmpty {
                // 连续空行只留一个间隔。
                if !lastWasGap { out.append(Line(kind: .gap, text: "")) }
                lastWasGap = true
                continue
            }
            lastWasGap = false
            if isDivider(line) {
                out.append(Line(kind: .divider, text: ""))
                continue
            }
            if line.hasPrefix(">") {
                let quoted = line.drop(while: { $0 == ">" || $0 == " " })
                out.append(Line(kind: .quote, text: String(quoted)))
                continue
            }
            if let mark = bulletMarks.first(where: { line.hasPrefix($0) }) {
                out.append(Line(kind: .bullet, text: String(line.dropFirst(mark.count)).trimmingCharacters(in: .whitespaces)))
                continue
            }
            if isNumbered(line) {
                out.append(Line(kind: .numbered, text: line))
                continue
            }
            if line.hasPrefix("#") {
                let level = line.prefix(while: { $0 == "#" }).count
                let text = line.drop(while: { $0 == "#" }).trimmingCharacters(in: .whitespaces)
                if !text.isEmpty {
                    out.append(Line(kind: level == 1 ? .title : .heading, text: text))
                    continue
                }
            }
            if isHeading(line) {
                out.append(Line(kind: .heading, text: line.trimmingCharacters(in: CharacterSet(charactersIn: "【】[]"))))
                continue
            }
            out.append(Line(kind: .body, text: line))
        }
        while out.last?.kind == .gap { out.removeLast() }
        while out.first?.kind == .gap { out.removeFirst() }
        return out
    }

    static func isDivider(_ line: String) -> Bool {
        guard line.count >= 3 else { return false }
        let set = Set(line.replacingOccurrences(of: " ", with: ""))
        return set.count == 1 && ["-", "_", "=", "*", "─", "—", "━", "~"].contains(String(set.first!))
    }

    /// 「1. 」「1、」「(1) 」「一、」开头。
    static func isNumbered(_ line: String) -> Bool {
        let chars = Array(line)
        var i = 0
        if i < chars.count, chars[i] == "(" || chars[i] == "（" { i += 1 }
        let digitsStart = i
        while i < chars.count, chars[i].isNumber, i - digitsStart < 3 { i += 1 }
        if i > digitsStart, i < chars.count {
            let mark = chars[i]
            if mark == "." || mark == "、" || mark == ")" || mark == "）" {
                return i + 1 < chars.count && (mark != "." || chars[i + 1] == " ")
            }
        }
        let chinese = "一二三四五六七八九十"
        if chars.count > 2, chinese.contains(chars[0]), chars[1] == "、" { return true }
        return false
    }

    /// 短的、以冒号结尾或被【】包住的一行当小标题。
    static func isHeading(_ line: String) -> Bool {
        guard line.count <= 24 else { return false }
        if line.hasPrefix("【") && line.hasSuffix("】") { return true }
        return (line.hasSuffix("：") || line.hasSuffix(":")) && !line.contains("http")
    }

    /// 正文里的链接（阅读窗口下方列出来，点了用浏览器打开）。
    static func links(_ text: String, limit: Int = 8) -> [URL] {
        guard let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue) else { return [] }
        var seen = Set<String>()
        var urls: [URL] = []
        for match in detector.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
            guard let url = match.url, ["http", "https"].contains(url.scheme?.lowercased() ?? ""), seen.insert(url.absoluteString).inserted else { continue }
            urls.append(url)
            if urls.count >= limit { break }
        }
        return urls
    }
}
