import Foundation

/// 解析后的邮件，只保留界面要用的字段（对应岛仔 mail.rs 的 `Parsed`）。
struct ParsedMail: Equatable {
    var from = ""
    var subject = ""
    var text = ""
    var html = ""
    /// text/calendar 正文（会议邀请的 .ics 原文）。
    var calendar = ""
    /// HTML 里加粗 / 标题 / 大字号的片段，纯文本为空时才收集（与上游一致）。
    var emphasized: [String] = []

    /// 优先纯文本；没有时从 HTML 转出。
    var body: String {
        let raw: String
        if !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            raw = text
        } else if !html.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            raw = OTP.htmlToText(html)
        } else {
            raw = ""
        }
        return raw.replacingOccurrences(of: "\r\n", with: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// 一行摘要，最多 120 字。
    var summary: String {
        let flat = body.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
        return flat.count > 120 ? String(flat.prefix(120)) + "…" : flat
    }

    /// 先看纯文本，没有再看 HTML 转出的文本（对应上游 `code_of`）。
    var code: String? {
        if let code = OTP.extract(subject: subject, body: text, emphasized: emphasized) { return code.text }
        if !html.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
           let code = OTP.extract(subject: subject, body: OTP.htmlToText(html), emphasized: emphasized) {
            return code.text
        }
        return nil
    }
}

/// 精简的 MIME 解析：头部折行、RFC 2047 编码字、multipart 递归、base64 / quoted-printable、常见中文字符集。
/// 只取 text/plain 与 text/html，附件直接跳过。
enum MIME {
    struct Part {
        var headers: [(name: String, value: String)]
        var body: Data
    }

    static func parse(_ raw: Data) -> ParsedMail {
        let top = split(raw)
        var mail = ParsedMail()
        mail.subject = decodeWords(header(top.headers, "Subject")).trimmingCharacters(in: .whitespacesAndNewlines)
        mail.from = displayName(decodeWords(header(top.headers, "From")))
        var plain = "", html = "", calendar = ""
        collect(top, depth: 0, plain: &plain, html: &html, calendar: &calendar)
        mail.text = plain
        mail.html = html
        mail.calendar = calendar
        if plain.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            mail.emphasized = OTP.emphasized(html)
        }
        return mail
    }

    // MARK: - 结构

    static func split(_ data: Data) -> Part {
        let bytes = [UInt8](data)
        var headerEnd = bytes.count, bodyStart = bytes.count
        var i = 0
        while i < bytes.count {
            if bytes[i] == 0x0A {
                if i + 1 < bytes.count, bytes[i + 1] == 0x0A {
                    headerEnd = i; bodyStart = i + 2; break
                }
                if i + 2 < bytes.count, bytes[i + 1] == 0x0D, bytes[i + 2] == 0x0A {
                    headerEnd = i; bodyStart = i + 3; break
                }
            }
            i += 1
        }
        // 第一行就是空行：没有头部。
        if bytes.starts(with: [0x0D, 0x0A]) { headerEnd = 0; bodyStart = 2 }
        else if bytes.first == 0x0A { headerEnd = 0; bodyStart = 1 }

        let headerText = decodeRaw(Data(bytes[0..<min(headerEnd, bytes.count)]))
        var headers: [(String, String)] = []
        for line in headerText.components(separatedBy: "\n") {
            let trimmedLine = line.hasSuffix("\r") ? String(line.dropLast()) : line
            if let first = trimmedLine.first, first == " " || first == "\t", !headers.isEmpty {
                // 折行：接到上一个头部后面。
                headers[headers.count - 1].1 += " " + trimmedLine.trimmingCharacters(in: .whitespaces)
            } else if let colon = trimmedLine.firstIndex(of: ":") {
                let name = String(trimmedLine[..<colon]).trimmingCharacters(in: .whitespaces)
                let value = String(trimmedLine[trimmedLine.index(after: colon)...]).trimmingCharacters(in: .whitespaces)
                headers.append((name, value))
            }
        }
        let body = bodyStart < bytes.count ? Data(bytes[bodyStart...]) : Data()
        return Part(headers: headers.map { (name: $0.0, value: $0.1) }, body: body)
    }

    private static func collect(_ part: Part, depth: Int, plain: inout String, html: inout String, calendar: inout String) {
        guard depth < 12 else { return }
        let type = contentType(header(part.headers, "Content-Type"))
        if type.mime.hasPrefix("multipart/"), let boundary = type.params["boundary"], !boundary.isEmpty {
            for child in multipart(part.body, boundary: boundary) {
                collect(split(child), depth: depth + 1, plain: &plain, html: &html, calendar: &calendar)
            }
            return
        }
        // 会议邀请：正文里的 text/calendar 和作为附件的 .ics 都收（和岛仔 mail_fetch.rs 一样）。
        if type.mime == "text/calendar" || type.mime == "application/ics" {
            let data = transferDecode(part.body, encoding: header(part.headers, "Content-Transfer-Encoding"))
            calendar += decode(data, charset: type.params["charset"]) + "\n"
            return
        }
        let disposition = header(part.headers, "Content-Disposition").lowercased()
        if disposition.hasPrefix("attachment") { return }
        let mime = type.mime.isEmpty ? "text/plain" : type.mime
        guard mime == "text/plain" || mime == "text/html" else { return }
        let data = transferDecode(part.body, encoding: header(part.headers, "Content-Transfer-Encoding"))
        let text = decode(data, charset: type.params["charset"])
        if mime == "text/plain" {
            plain += text + "\n"
        } else {
            html += text + "\n"
        }
    }

    /// 按「--boundary」行切分子部分；没有结束行（邮件被截断）时保留最后一段。
    static func multipart(_ body: Data, boundary: String) -> [Data] {
        let bytes = [UInt8](body)
        let delimiter = [UInt8](("--" + boundary).utf8)

        // 每一行的 [开始, 结束)，结束不含换行符。
        var lines: [(start: Int, end: Int, next: Int)] = []
        var start = 0
        while start < bytes.count {
            var end = start
            while end < bytes.count, bytes[end] != 0x0A { end += 1 }
            let next = min(end + 1, bytes.count)
            var contentEnd = end
            if contentEnd > start, bytes[contentEnd - 1] == 0x0D { contentEnd -= 1 }
            lines.append((start, contentEnd, next))
            start = next
        }

        func kind(_ line: (start: Int, end: Int, next: Int)) -> (isDelimiter: Bool, closing: Bool) {
            let length = line.end - line.start
            guard length >= delimiter.count, Array(bytes[line.start..<(line.start + delimiter.count)]) == delimiter else { return (false, false) }
            let rest = bytes[(line.start + delimiter.count)..<line.end]
            if rest.starts(with: [0x2D, 0x2D]) { return (true, true) }
            // 分隔线后面只能跟空白，避免把前缀相同的嵌套分隔线认错。
            return (rest.allSatisfy { $0 == 0x20 || $0 == 0x09 }, false)
        }

        var parts: [Data] = []
        var partStart: Int?
        for line in lines {
            let (isDelimiter, closing) = kind(line)
            guard isDelimiter else { continue }
            if let s = partStart {
                // 子部分到分隔线前一个换行为止。
                var e = line.start
                if e > s, bytes[e - 1] == 0x0A { e -= 1 }
                if e > s, bytes[e - 1] == 0x0D { e -= 1 }
                parts.append(Data(bytes[s..<max(s, e)]))
            }
            if closing {
                partStart = nil
                break
            }
            partStart = line.next
        }
        if let s = partStart, s < bytes.count {
            parts.append(Data(bytes[s...]))
        }
        return parts
    }

    // MARK: - 头部

    static func header(_ headers: [(name: String, value: String)], _ name: String) -> String {
        headers.first { $0.name.caseInsensitiveCompare(name) == .orderedSame }?.value ?? ""
    }

    static func contentType(_ value: String) -> (mime: String, params: [String: String]) {
        let pieces = splitParams(value)
        let mime = (pieces.first ?? "").trimmingCharacters(in: .whitespaces).lowercased()
        var params: [String: String] = [:]
        for piece in pieces.dropFirst() {
            guard let eq = piece.firstIndex(of: "=") else { continue }
            var key = piece[..<eq].trimmingCharacters(in: .whitespaces).lowercased()
            var val = piece[piece.index(after: eq)...].trimmingCharacters(in: .whitespaces)
            if val.hasPrefix("\""), val.hasSuffix("\""), val.count >= 2 { val = String(val.dropFirst().dropLast()) }
            // RFC 2231：charset*=utf-8''... 只取字符集名。
            if key.hasSuffix("*") {
                key.removeLast()
                if let quote = val.firstIndex(of: "'") { val = String(val[..<quote]) }
            }
            params[key] = val
        }
        return (mime, params)
    }

    /// 按分号切参数，忽略引号里的分号。
    private static func splitParams(_ value: String) -> [String] {
        var out: [String] = [], current = "", quoted = false
        for character in value {
            if character == "\"" { quoted.toggle() }
            if character == ";" && !quoted {
                out.append(current); current = ""
            } else {
                current.append(character)
            }
        }
        out.append(current)
        return out
    }

    private static let encodedWord = try! NSRegularExpression(pattern: #"=\?([^?\s]+)\?([bBqQ])\?([^?]*)\?="#)
    private static let gapBetweenWords = try! NSRegularExpression(pattern: #"(\?=)\s+(=\?)"#)

    /// RFC 2047：=?charset?B?...?= / =?charset?Q?...?=。相邻编码字之间的空白要去掉。
    static func decodeWords(_ value: String) -> String {
        guard value.contains("=?") else { return value }
        let joined = gapBetweenWords.stringByReplacingMatches(in: value, range: NSRange(value.startIndex..., in: value), withTemplate: "$1$2")
        let ns = joined as NSString
        var out = ""
        var cursor = 0
        for match in encodedWord.matches(in: joined, range: NSRange(location: 0, length: ns.length)) {
            out += ns.substring(with: NSRange(location: cursor, length: match.range.location - cursor))
            let charset = ns.substring(with: match.range(at: 1))
            let mode = ns.substring(with: match.range(at: 2)).uppercased()
            let payload = ns.substring(with: match.range(at: 3))
            let data: Data
            if mode == "B" {
                data = base64(payload)
            } else {
                data = quotedPrintable(payload.replacingOccurrences(of: "_", with: " "), header: true)
            }
            out += decode(data, charset: charset)
            cursor = match.range.location + match.range.length
        }
        out += ns.substring(from: cursor)
        return out
    }

    /// 「名字 <地址>」取名字，没有名字取地址。
    static func displayName(_ value: String) -> String {
        let trimmed = value.trimmingCharacters(in: .whitespaces)
        if let lt = trimmed.firstIndex(of: "<") {
            let name = trimmed[..<lt].trimmingCharacters(in: .whitespaces).trimmingCharacters(in: CharacterSet(charactersIn: "\""))
            if !name.isEmpty { return name }
            if let gt = trimmed.firstIndex(of: ">"), lt < gt {
                return String(trimmed[trimmed.index(after: lt)..<gt])
            }
        }
        return trimmed.trimmingCharacters(in: CharacterSet(charactersIn: "\""))
    }

    // MARK: - 编码

    static func transferDecode(_ data: Data, encoding: String) -> Data {
        switch encoding.trimmingCharacters(in: .whitespaces).lowercased() {
        case "base64":
            return base64(String(decoding: data, as: UTF8.self))
        case "quoted-printable":
            return quotedPrintable(String(decoding: data, as: UTF8.self), header: false)
        default:
            return data
        }
    }

    static func base64(_ text: String) -> Data {
        // 只保留 base64 字符；遇到第一个「=」就结束。
        var cleaned: [UInt8] = []
        cleaned.reserveCapacity(text.utf8.count)
        for byte in text.utf8 {
            let isAlphabet = (0x41...0x5A).contains(byte) || (0x61...0x7A).contains(byte) || (0x30...0x39).contains(byte) || byte == 0x2B || byte == 0x2F
            if isAlphabet {
                cleaned.append(byte)
            } else if byte == 0x3D {
                break
            }
        }
        // 被截断的正文：不足 4 位的尾巴能补齐就补，补不了就丢掉。
        let rest = cleaned.count % 4
        if rest == 1 {
            cleaned.removeLast()
        } else if rest > 1 {
            cleaned += Array(repeating: 0x3D, count: 4 - rest)
        }
        return Data(base64Encoded: Data(cleaned)) ?? Data()
    }

    static func quotedPrintable(_ text: String, header: Bool) -> Data {
        var out = Data()
        let bytes = Array(text.utf8)
        var i = 0
        func hex(_ b: UInt8) -> UInt8? {
            switch b {
            case 0x30...0x39: return b - 0x30
            case 0x41...0x46: return b - 0x41 + 10
            case 0x61...0x66: return b - 0x61 + 10
            default: return nil
            }
        }
        while i < bytes.count {
            let b = bytes[i]
            if b == 0x3D {
                // 软换行
                if i + 1 < bytes.count, bytes[i + 1] == 0x0A { i += 2; continue }
                if i + 2 < bytes.count, bytes[i + 1] == 0x0D, bytes[i + 2] == 0x0A { i += 3; continue }
                if i + 2 < bytes.count, let h = hex(bytes[i + 1]), let l = hex(bytes[i + 2]) {
                    out.append(h << 4 | l); i += 3; continue
                }
            }
            out.append(b)
            i += 1
        }
        return out
    }

    /// 按声明的字符集解码；GB2312 / GBK 一律按 GB18030（超集）。声明错误或没声明时依次尝试 UTF-8、GB18030。
    static func decode(_ data: Data, charset: String?) -> String {
        if let encoding = encoding(for: charset), let text = String(data: data, encoding: encoding) {
            return text
        }
        return decodeRaw(data)
    }

    static func decodeRaw(_ data: Data) -> String {
        if let text = String(data: data, encoding: .utf8) { return text }
        if let gb = encoding(for: "gb18030"), let text = String(data: data, encoding: gb) { return text }
        return String(decoding: data, as: UTF8.self)
    }

    private static func encoding(for charset: String?) -> String.Encoding? {
        guard var name = charset?.trimmingCharacters(in: .whitespaces).lowercased(), !name.isEmpty else { return nil }
        if ["gb2312", "gbk", "x-gbk", "cp936", "euc-cn", "hz-gb-2312"].contains(name) { name = "gb18030" }
        if name == "utf8" { name = "utf-8" }
        if name == "us-ascii" || name == "ascii" { return .utf8 }
        let cf = CFStringConvertIANACharSetNameToEncoding(name as CFString)
        guard cf != kCFStringEncodingInvalidId else { return nil }
        return String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(cf))
    }
}
