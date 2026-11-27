import Foundation

/// 验证码提取。逐函数移植自岛仔 src/otp.rs（v0.6.70）：
///
/// 加权打分而不是单条正则：单正则会把订单号、金额、电话当验证码。
/// 门槛 65 分——宁可漏，不可错。
///
/// 上游按 UTF-8 字节切片、按 `char`（Unicode 标量）计数；这里统一按 Unicode 标量下标工作，
/// 窗口大小（前 40 个字符、后 8 个字符……）与上游一致。
enum OTP {
    struct Code: Equatable {
        var text: String
        var score: Int
    }

    /// 上岛门槛：低于这个分数只当作普通消息。
    static let threshold = 65

    // MARK: - 词表与正则

    private static func regex(_ pattern: String) -> NSRegularExpression {
        try! NSRegularExpression(pattern: pattern)
    }

    static let strong = regex(
        #"(?i)[验驗][证證][码碼]|校[验驗][码碼]|[确確][认認][码碼]|[动動][态態](?:密)?[码碼]|安全[码碼]|登[录錄入][码碼]|激活[码碼]|"#
        + #"一次性(?:密[码碼]|口令)|otp|one[-\s]?time\s+(?:code|password|passcode)|"#
        + #"verification\s+code|security\s+code|auth(?:entication)?\s+code|"#
        + #"passcode|\bcode\b|認証コード|인증번호"#
    )

    static let weak = regex(
        #"(?i)登[录錄入陆陸]|[验驗][证證]|校[验驗]|身份|[确確][认認]|安全|"#
        + #"sign[-\s]?in|log[-\s]?in|verify|verification|confirm|authenticate"#
    )

    /// 字母前缀、带分隔的 3-4 位分组、4-8 位数字、4-8 位字母数字。
    static let candidate = regex(
        #"(?:[A-Za-z]{1,3}-)?"#
        + #"(?:\d{3,4}[- ]\d{3,4}|\d{4}-\d{4}|[A-Za-z0-9]{3,4}-[A-Za-z0-9]{3,4}|\d{4,8}|[A-Za-z0-9]{4,8})"#
    )

    static let clock = regex(#"\d{1,2}:\d{2}"#)

    static let orderWords = [
        "订单", "单号", "快递", "运单", "物流", "包裹", "编号", "序号", "发票", "金额", "合计",
        "实付", "应付", "电话", "手机号", "会议号", "会议", "卡尾号", "尾号", "邮编", "sku",
        "訂單", "單號", "快遞", "運單", "編號", "序號", "發票", "金額", "合計", "實付", "應付", "電話", "手機號", "會議", "尾號", "郵編",
        "order", "track", "invoice", "amount", "phone", "meeting", "card ending",
    ]
    static let moneyWords = ["¥", "￥", "$", "€", "元", "价格", "金额", "合计", "实付", "应付", "價格", "金額", "合計", "實付", "應付"]
    static let promoWords = [
        "优惠", "折扣", "促销", "满减", "券", "红包", "coupon", "promo", "discount", "sale",
        "優惠", "促銷", "滿減", "紅包",
    ]
    static let expireWords = [
        "有效", "过期", "失效", "expire", "valid", "minutes", "分钟", "小时内", "過期", "分鐘", "小時內",
    ]

    /// 纯字母验证码不能是这些普通单词。
    static let prose: Set<String> = [
        "please", "verify", "confirm", "code", "your", "this", "that", "enter", "click", "continue",
        "account", "email", "password", "security", "valid", "invalid", "expired", "expires", "expire",
        "required", "secret", "secure", "private", "unique", "ready", "active", "inactive", "pending", "sent", "received",
        "request", "requested", "welcome", "thanks", "thank", "regards", "dear", "hello", "team",
        "support", "help", "here", "open", "login", "signin", "sign", "will", "soon", "sample", "example",
        "test", "token", "success", "failure", "correct", "check", "located", "below", "above",
        "copy", "paste", "next", "back", "cancel", "close", "submit", "resend", "retry", "start", "finish",
        "send", "reset", "refresh", "change", "update", "updated", "enabled", "disabled", "complete",
        "only", "none", "normal", "unknown", "missing", "allowed", "denied", "blocked",
        "google", "github", "openai", "apple", "amazon",
    ]

    private static let quoteScalars: Set<Unicode.Scalar> = Set("\"'“”‘’「」`".unicodeScalars)
    private static let gapSeparators: Set<Unicode.Scalar> = [":", "：", "="]
    private static let badTailStarts: Set<Unicode.Scalar> = ["@", "/", "\\", "_", "-"]
    private static let terminalStarts: Set<Unicode.Scalar> = ["\r", "\n", ".", ",", "，", "。", ";", "；", "!", "！", ")", "）"]
    private static let lineEndPunctuation: Set<Unicode.Scalar> = ["。", "，", ",", ".", "！", "!", "、", ";", "；"]
    private static let tabOrSpace: Set<Unicode.Scalar> = [" ", "\t"]

    // MARK: - 入口

    /// 从主题 + 正文里挑出最像验证码的一个；`emphasized` 是 HTML 里加粗 / 大字号片段的纯文本。
    static func extract(subject rawSubject: String, body rawBody: String, emphasized: [String] = []) -> Code? {
        let subject = normalize(rawSubject)
        let body = normalize(String(String.UnicodeScalarView(rawBody.unicodeScalars.prefix(6000))))
        let hay = ScalarText(subject + "\n" + body)
        let subjectEnd = subject.unicodeScalars.count + 1
        let emph = emphasized.map(normalize)

        var best: (score: Int, position: Int, inSubject: Bool, code: Code)?
        var alphabetic: Code?
        var alphabeticAmbiguous = false

        for (start, end) in hay.matches(candidate) {
            // 只认 ASCII 字母数字边界：中文紧贴验证码是常态，不能当边界外丢弃。
            if let prev = hay.scalar(start - 1), prev.isASCIIAlphanumeric { continue }
            if let next = hay.scalar(end), next.isASCIIAlphanumeric { continue }
            let text = hay.sub(start, end)

            if text.unicodeScalars.allSatisfy({ ($0.isASCII && CharacterSet.letters.contains($0)) || $0 == "-" || $0 == " " }) {
                if alphabeticCode(hay: hay, start: start, end: end, text: text, emph: emph) {
                    if let previous = alphabetic {
                        alphabeticAmbiguous = alphabeticAmbiguous || previous.text != text
                    } else {
                        alphabetic = Code(text: text, score: threshold)
                    }
                }
                continue
            }

            guard let scored = scoreCandidate(hay: hay, start: start, end: end, text: text, subjectEnd: subjectEnd, emph: emph) else { continue }
            let score = scored.score
            // 没有强信号（强关键词 / 主题 / HTML 强调 / 独占行 / 冒号后）就不算验证码。
            if !scored.strongSignal { continue }
            let inSubject = start < subjectEnd
            let better: Bool
            if let kept = best {
                better = score > kept.score
                    || (score == kept.score && inSubject && !kept.inSubject)
                    || (score == kept.score && inSubject == kept.inSubject && start < kept.position)
            } else {
                better = true
            }
            if better {
                best = (score, start, inSubject, Code(text: text, score: score))
            }
        }

        if let best, best.code.score >= threshold { return best.code }
        return alphabeticAmbiguous ? nil : alphabetic
    }

    // MARK: - 纯字母

    /// 纯字母只接受明确的验证码字段，不能靠标题、大小写或强调样式累积成高分。
    private static func alphabeticCode(hay: ScalarText, start: Int, end: Int, text: String, emph: [String]) -> Bool {
        let core = text.replacingOccurrences(of: "-", with: "").replacingOccurrences(of: " ", with: "")
        guard (4...8).contains(core.unicodeScalars.count),
              core.unicodeScalars.allSatisfy({ $0.isASCII && CharacterSet.letters.contains($0) }),
              !prose.contains(core.lowercased()) else { return false }

        let prefix = ScalarText(hay.before(start, 64))
        let labels = prefix.matches(strong).filter { range in
            prefix.sub(range.0, range.1).lowercased() != "code"
                && !(prefix.scalar(range.0 - 1)?.isASCIIAlphanumeric ?? false)
                && !(prefix.scalar(range.1)?.isASCIIAlphanumeric ?? false)
        }
        guard let label = labels.last else { return false }

        let rawGap = prefix.sub(label.1, prefix.count)
        var gap = rawGap.trimmingCharacters(in: .whitespacesAndNewlines)
        gap = trimEnd(gap, quoteScalars).trimmingCharacters(in: .whitespacesAndNewlines)
        gap = trimEnd(gap, gapSeparators).trimmingCharacters(in: .whitespacesAndNewlines).asciiLowercased
        guard ["", "is", "为", "為", "是"].contains(gap) else { return false }

        let tail = trimStart(trimStart(hay.sub(end, hay.count), quoteScalars), tabOrSpace)
        let tailScalars = Array(tail.unicodeScalars)
        if let first = tailScalars.first {
            if badTailStarts.contains(first) { return false }
            if first == ".", tailScalars.count > 1, tailScalars[1].isASCIIAlphanumeric { return false }
        }
        let terminal: Bool
        if let first = tailScalars.first {
            terminal = terminalStarts.contains(first)
        } else {
            terminal = true
        }

        let lineStart = hay.lastIndex(of: "\n", before: start).map { $0 + 1 } ?? 0
        let lineEnd = hay.firstIndex(of: "\n", from: end) ?? hay.count
        let ownLine = trimBoth(hay.sub(lineStart, lineEnd).trimmingCharacters(in: .whitespacesAndNewlines), quoteScalars) == text
        let exactEmphasis = emph.contains { $0.trimmingCharacters(in: .whitespacesAndNewlines) == text }

        if !terminal && !exactEmphasis { return false }
        let gapHasSeparator = rawGap.unicodeScalars.contains { gapSeparators.contains($0) }
        if rawGap.unicodeScalars.contains("\n") {
            if !ownLine && !exactEmphasis { return false }
        } else if !gapHasSeparator
                    && !(gap != "" && core.unicodeScalars.filter({ $0.isASCII && CharacterSet.uppercaseLetters.contains($0) }).count >= 2)
                    && !exactEmphasis {
            return false
        }
        return !has(hay.around(start, end, 6), moneyWords)
            && !has(hay.before(start, 20), orderWords)
            && !has(hay.after(end, 8), orderWords)
            && !has(hay.around(start, end, 40), promoWords)
    }

    // MARK: - 打分

    private static func scoreCandidate(hay: ScalarText, start: Int, end: Int, text: String, subjectEnd: Int, emph: [String]) -> (score: Int, strongSignal: Bool)? {
        let core = text.unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) }
        let digits = core.filter { $0.isASCII && CharacterSet.decimalDigits.contains($0) }.count
        let letters = core.filter { $0.isASCII && CharacterSet.letters.contains($0) }.count
        if digits == 0 { return nil }
        let mixed = letters > 0
        let separated = text.unicodeScalars.contains { $0 == "-" || $0 == " " }
        let length = core.count

        var score: Int
        if mixed {
            if length < 5 { return nil }
            score = length == 6 ? 20 : (separated ? 22 : 14)
        } else {
            switch length {
            case 6: score = separated ? 28 : 30
            case 7, 8: score = separated ? 22 : 18
            case 5: score = 20
            case 4: score = 16
            default: return nil
            }
        }

        let b40 = hay.before(start, 40)
        let b250 = hay.before(start, 250)
        let b60 = hay.before(start, 60)
        let a40 = hay.after(end, 40)

        // ---- 硬丢弃：URL / 邮箱 / 日期时间 / 电话 / 订单金额卡号 ----
        let left = hay.lastIndex(before: start) { $0.properties.isWhitespace }.map { $0 + 1 } ?? 0
        let right = hay.firstIndex(from: end) { $0.properties.isWhitespace } ?? hay.count
        let token = hay.sub(left, right)
        let tokenLower = token.asciiLowercased
        if tokenLower.contains("http") || tokenLower.contains("www.") || token.contains("/") || token.contains("@") {
            return nil
        }
        let dateWindow = hay.around(start, end, 6)
        if has(dateWindow, ["年", "月", "日", "有效期至"]) || matches(clock, dateWindow) || matches(clock, hay.before(start, 8)) {
            return nil
        }
        if has(hay.around(start, end, 6), moneyWords) { return nil }
        // 订单 / 电话 / 会议号这类词只认紧邻的前文与极短的后续：
        // 真实验证码后面常跟「如非本人操作…订单号…」这类无关尾巴，窗口放宽会把真码误杀。
        if has(hay.before(start, 20), orderWords) || has(hay.after(end, 8), orderWords) { return nil }
        // 4 位年份：直接判负，掉到门槛以下。
        if length == 4, !mixed, let year = Int(String(core)), (1900...2100).contains(year) {
            score -= 35
        }

        // ---- 正向信号 ----
        let strongBefore = matches(strong, b40)
        if strongBefore {
            score += 40
        } else if matches(strong, b250) {
            score += 22
        } else if matches(weak, b60) {
            score += 15
        }
        let strongAfter = matches(strong, a40)
        if strongAfter { score += 28 }

        let lineStart = hay.lastIndex(of: "\n", before: start).map { $0 + 1 } ?? 0
        let lineEnd = hay.firstIndex(of: "\n", from: start) ?? hay.count
        var line = hay.sub(lineStart, lineEnd).trimmingCharacters(in: .whitespacesAndNewlines)
        line = trimEnd(line, lineEndPunctuation).trimmingCharacters(in: .whitespacesAndNewlines)
        let ownLine = line == text
        let colon = trimEndWhitespace(hay.sub(0, start)).hasSuffix(":")
        let inSubject = start < subjectEnd
        let isEmphasis = emph.contains { $0.contains(text) }

        if mixed && !(ownLine || colon || inSubject || isEmphasis) { return nil }

        if ownLine { score += 15 }
        if colon { score += 10 }
        if inSubject { score += 15 }
        if isEmphasis { score += 25 }
        if has(b40, ["验证码是", "验证码为", "校验码是", "驗證碼是", "驗證碼為", "校驗碼是", "code is", "code:"]) { score += 5 }
        if has(a40, expireWords) || has(b60, expireWords) { score += 5 }
        if has(hay.around(start, end, 40), promoWords) { score -= 30 }

        // 强信号：任何一个成立才允许上岛展示。
        let strongSignal = strongBefore || strongAfter || inSubject || isEmphasis || ownLine || colon
        return (score, strongSignal)
    }

    // MARK: - 文本工具

    /// 全角转半角、去零宽字符、全角空格归一。
    static func normalize(_ text: String) -> String {
        var out = String.UnicodeScalarView()
        for scalar in text.unicodeScalars {
            switch scalar.value {
            case 0x200B, 0x200C, 0x200D, 0xFEFF, 0x2060:
                continue
            case 0x3000:
                out.append(" ")
            case 0xFF01...0xFF5E:
                out.append(Unicode.Scalar(scalar.value - 0xFEE0) ?? scalar)
            default:
                out.append(scalar)
            }
        }
        return String(out)
    }

    static func has(_ window: String, _ words: [String]) -> Bool {
        let lower = window.asciiLowercased
        return words.contains { lower.contains($0) }
    }

    static func matches(_ pattern: NSRegularExpression, _ text: String) -> Bool {
        pattern.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) != nil
    }

    private static func trimEnd(_ text: String, _ set: Set<Unicode.Scalar>) -> String {
        var scalars = Array(text.unicodeScalars)
        while let last = scalars.last, set.contains(last) { scalars.removeLast() }
        return String(String.UnicodeScalarView(scalars))
    }

    private static func trimStart(_ text: String, _ set: Set<Unicode.Scalar>) -> String {
        String(String.UnicodeScalarView(text.unicodeScalars.drop { set.contains($0) }))
    }

    private static func trimBoth(_ text: String, _ set: Set<Unicode.Scalar>) -> String {
        trimEnd(trimStart(text, set), set)
    }

    private static func trimEndWhitespace(_ text: String) -> String {
        var scalars = Array(text.unicodeScalars)
        while let last = scalars.last, last.properties.isWhitespace { scalars.removeLast() }
        return String(String.UnicodeScalarView(scalars))
    }

    // MARK: - HTML

    private static let scriptBlock = try! NSRegularExpression(pattern: #"<(?:script|style)[^>]*>.*?</(?:script|style)>"#, options: [.caseInsensitive, .dotMatchesLineSeparators])
    private static let anyTag = try! NSRegularExpression(pattern: #"<[^>]+>"#, options: [.dotMatchesLineSeparators])
    private static let lineBreakTag = try! NSRegularExpression(pattern: #"<br\s*/?>|</p>|</div>|</tr>|</li>|</h[1-6]>"#, options: [.caseInsensitive])
    private static let emphasisTag = try! NSRegularExpression(
        pattern: #"<(?:b|strong|h[1-6])[^>]*>(.*?)</(?:b|strong|h[1-6])>|<span[^>]*font-size:\s*(?:2\d|3\d|4\d)px[^>]*>(.*?)</span>"#,
        options: [.caseInsensitive, .dotMatchesLineSeparators]
    )

    private static func replace(_ pattern: NSRegularExpression, in text: String, with template: String) -> String {
        pattern.stringByReplacingMatches(in: text, range: NSRange(text.startIndex..., in: text), withTemplate: NSRegularExpression.escapedTemplate(for: template))
    }

    /// HTML → 纯文本：去脚本样式、块级标签转换行、解常见实体、压缩空白。
    static func htmlToText(_ html: String) -> String {
        var text = HTMLText.visible(html)
        text = replace(scriptBlock, in: text, with: " ")
        text = replace(lineBreakTag, in: text, with: "\n")
        text = replace(anyTag, in: text, with: "")
        text = HTMLText.decodeEntities(text)
        var out = ""
        // 按标量 \n 切行：Swift 把 \r\n 当成一个字符，按字符切会漏掉 CRLF 换行。
        for line in text.unicodeScalars.split(separator: "\n", omittingEmptySubsequences: false) {
            let words = line.split { $0.properties.isWhitespace }.map { String(String.UnicodeScalarView($0)) }
            let joined = words.joined(separator: " ")
            if !joined.isEmpty {
                out += joined + "\n"
            }
        }
        return out
    }

    /// HTML 里被「当码呈现」的片段：加粗、标题、大字号 span。
    static func emphasized(_ html: String) -> [String] {
        let ns = html as NSString
        return emphasisTag.matches(in: html, range: NSRange(location: 0, length: ns.length)).compactMap { match in
            for group in [1, 2] {
                let range = match.range(at: group)
                if range.location != NSNotFound {
                    let text = htmlToText(ns.substring(with: range)).trimmingCharacters(in: .whitespacesAndNewlines)
                    return text.isEmpty ? nil : text
                }
            }
            return nil
        }
    }
}

/// 岛仔 src/mail_format.rs 的 `visible_html` 与 `decode`。
enum HTMLText {
    private static let tag = try! NSRegularExpression(pattern: #"<\s*(/?)\s*([a-z][a-z0-9:-]*)\b((?:"[^"]*"|'[^']*'|[^'">])*)>"#, options: [.caseInsensitive, .dotMatchesLineSeparators])
    private static let hidden = try! NSRegularExpression(pattern: #"(?:^|\s)hidden(?:\s|=|/|$)|\bstyle\s*=\s*["'][^"']*(?:display\s*:\s*none|mso-hide\s*:\s*all|visibility\s*:\s*hidden)[^"']*["']"#, options: [.caseInsensitive, .dotMatchesLineSeparators])
    private static let voidElements: Set<String> = ["area", "base", "br", "col", "embed", "hr", "img", "input", "link", "meta", "param", "source", "track", "wbr"]

    /// 按元素层级跳过隐藏块，避免嵌套标签提前结束隐藏范围。
    static func visible(_ html: String) -> String {
        let ns = html as NSString
        var out = ""
        var stack: [String] = []
        var cursor = 0
        for match in tag.matches(in: html, range: NSRange(location: 0, length: ns.length)) {
            let whole = match.range
            let closing = ns.substring(with: match.range(at: 1)) == "/"
            let name = ns.substring(with: match.range(at: 2)).lowercased()
            let attrs = ns.substring(with: match.range(at: 3))
            if stack.isEmpty {
                out += ns.substring(with: NSRange(location: cursor, length: whole.location - cursor))
            }
            if closing {
                if let at = stack.lastIndex(of: name) {
                    stack.removeSubrange(at...)
                } else if stack.isEmpty {
                    out += ns.substring(with: whole)
                }
            } else {
                let hide = !stack.isEmpty || OTP.matches(hidden, attrs)
                if !hide { out += ns.substring(with: whole) }
                let selfClosing = attrs.trimmingCharacters(in: .whitespacesAndNewlines).hasSuffix("/")
                if hide && !selfClosing && !voidElements.contains(name) {
                    stack.append(name)
                }
            }
            cursor = whole.location + whole.length
        }
        if stack.isEmpty {
            out += ns.substring(from: cursor)
        }
        return out
    }

    static func decodeEntities(_ text: String) -> String {
        let scalars = Array(text.unicodeScalars)
        var out = String.UnicodeScalarView()
        var i = 0
        while i < scalars.count {
            let scalar = scalars[i]
            guard scalar == "&" else {
                out.append(scalar)
                i += 1
                continue
            }
            let window = scalars[i..<min(scalars.count, i + 11)]
            guard let semicolon = window.firstIndex(of: ";") else {
                out.append(scalar)
                i += 1
                continue
            }
            let entity = String(String.UnicodeScalarView(scalars[(i + 1)..<semicolon]))
            if let decoded = decode(entity: entity) {
                out.append(decoded)
                i = semicolon + 1
            } else {
                out.append(scalar)
                i += 1
            }
        }
        return String(out)
    }

    private static func decode(entity: String) -> Unicode.Scalar? {
        switch entity {
        case "nbsp", "#160", "ensp", "emsp", "thinsp", "#8194", "#8195", "#8201": return " "
        case "amp": return "&"
        case "lt": return "<"
        case "gt": return ">"
        case "quot": return "\""
        case "apos", "#39": return "'"
        case "middot", "#183", "bull", "#8226": return "·"
        case "mdash": return "—"
        case "ndash": return "–"
        case "hellip": return "…"
        case "copy": return "©"
        case "reg": return "®"
        case "zwnj": return "\u{200C}"
        case "zwj": return "\u{200D}"
        case "shy": return "\u{00AD}"
        default:
            if entity.hasPrefix("#x") || entity.hasPrefix("#X") {
                return UInt32(entity.dropFirst(2), radix: 16).flatMap { Unicode.Scalar($0) }
            }
            if entity.hasPrefix("#") {
                return UInt32(entity.dropFirst(), radix: 10).flatMap { Unicode.Scalar($0) }
            }
            return nil
        }
    }
}

/// 按 Unicode 标量下标访问的文本，对应上游的 `&str` + `char` 计数。
struct ScalarText {
    let scalars: [Unicode.Scalar]
    let string: String
    /// UTF-16 偏移 → 标量下标（NSRegularExpression 返回 UTF-16 范围）。
    private let utf16ToScalar: [Int]

    init(_ string: String) {
        self.string = string
        scalars = Array(string.unicodeScalars)
        var map: [Int] = []
        map.reserveCapacity(string.utf16.count + 1)
        for (index, scalar) in scalars.enumerated() {
            map.append(index)
            if scalar.utf16.count == 2 { map.append(index) }
        }
        map.append(scalars.count)
        utf16ToScalar = map
    }

    var count: Int { scalars.count }

    func scalar(_ index: Int) -> Unicode.Scalar? {
        scalars.indices.contains(index) ? scalars[index] : nil
    }

    func sub(_ start: Int, _ end: Int) -> String {
        let a = max(0, min(start, count)), b = max(a, min(end, count))
        return String(String.UnicodeScalarView(scalars[a..<b]))
    }

    func before(_ at: Int, _ n: Int) -> String { sub(at - n, at) }
    func after(_ at: Int, _ n: Int) -> String { sub(at, at + n) }
    func around(_ start: Int, _ end: Int, _ n: Int) -> String { before(start, n) + after(end, n) }

    /// 所有不重叠匹配的标量范围。
    func matches(_ pattern: NSRegularExpression) -> [(Int, Int)] {
        let length = string.utf16.count
        return pattern.matches(in: string, range: NSRange(location: 0, length: length)).map { match in
            (utf16ToScalar[match.range.location], utf16ToScalar[match.range.location + match.range.length])
        }
    }

    func lastIndex(of scalar: Unicode.Scalar, before index: Int) -> Int? {
        lastIndex(before: index) { $0 == scalar }
    }

    func firstIndex(of scalar: Unicode.Scalar, from index: Int) -> Int? {
        firstIndex(from: index) { $0 == scalar }
    }

    func lastIndex(before index: Int, where predicate: (Unicode.Scalar) -> Bool) -> Int? {
        var i = min(index, count) - 1
        while i >= 0 {
            if predicate(scalars[i]) { return i }
            i -= 1
        }
        return nil
    }

    func firstIndex(from index: Int, where predicate: (Unicode.Scalar) -> Bool) -> Int? {
        var i = max(0, index)
        while i < count {
            if predicate(scalars[i]) { return i }
            i += 1
        }
        return nil
    }
}

extension Unicode.Scalar {
    var isASCIIAlphanumeric: Bool {
        isASCII && (("a"..."z").contains(self) || ("A"..."Z").contains(self) || ("0"..."9").contains(self))
    }
}

extension String {
    /// 只把 ASCII 字母转小写（与 Rust `to_ascii_lowercase` 一致）。
    var asciiLowercased: String {
        String(String.UnicodeScalarView(unicodeScalars.map { scalar in
            ("A"..."Z").contains(scalar) ? Unicode.Scalar(scalar.value + 32)! : scalar
        }))
    }
}
