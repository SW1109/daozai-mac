import Foundation

/// 邮件里的会议邀请。移植自岛仔 mail.rs 的 Meeting / meetings_of / event_of。
struct MailMeeting: Equatable, Sendable {
    var title: String
    var start: Date
    /// 来源给的结束时间；缺失或无效时不推测时长。
    var end: Date?
    var allDay: Bool
    /// iCalendar 的 UID。
    var uid: String
}

enum MailCalendar {
    /// 取第一个有效的 VEVENT。普通邮件没有日历部分时返回 nil，不从正文猜日期。
    static func meeting(_ calendar: String) -> MailMeeting? {
        meetings(calendar).first
    }

    static func meetings(_ calendar: String) -> [MailMeeting] {
        // RFC 5545 折行：以空格或制表符开头的行接到上一行。
        var lines: [String] = []
        for raw in calendar.components(separatedBy: "\n") {
            let line = raw.hasSuffix("\r") ? String(raw.dropLast()) : raw
            if (line.hasPrefix(" ") || line.hasPrefix("\t")) && !lines.isEmpty {
                lines[lines.count - 1] += String(line.dropFirst())
            } else {
                lines.append(line)
            }
        }
        var out: [MailMeeting] = []
        var fields: [(String, String)] = []
        var inEvent = false
        var cancelled = false
        var nested = 0
        for line in lines {
            let up = line.uppercased()
            if up == "BEGIN:VCALENDAR" { cancelled = false }
            if !inEvent && up == "METHOD:CANCEL" { cancelled = true }
            if up == "BEGIN:VEVENT" {
                inEvent = true
                nested = 0
                fields.removeAll()
                continue
            }
            if up == "END:VEVENT" {
                if inEvent && !cancelled, let meeting = event(fields) { out.append(meeting) }
                inEvent = false
                continue
            }
            guard inEvent else { continue }
            // 提醒（VALARM）之类嵌套块里的字段不算会议本身的。
            if up.hasPrefix("BEGIN:") { nested += 1; continue }
            if up.hasPrefix("END:") { nested = max(0, nested - 1); continue }
            if nested > 0 { continue }
            guard let colon = line.firstIndex(of: ":") else { continue }
            let head = String(line[..<colon])
            let value = String(line[line.index(after: colon)...]).trimmingCharacters(in: .whitespaces)
            let parts = head.split(separator: ";").map(String.init)
            let name = (parts.first ?? "").uppercased()
            if name == "DTSTART" || name == "DTEND" {
                for param in parts.dropFirst() {
                    let pair = param.split(separator: "=", maxSplits: 1).map(String.init)
                    if pair.count == 2, pair[0].caseInsensitiveCompare("TZID") == .orderedSame {
                        fields.append((name + "-TZID", pair[1].trimmingCharacters(in: CharacterSet(charactersIn: "\""))))
                    }
                }
            }
            fields.append((name, value))
        }
        return out
    }

    private static func event(_ fields: [(String, String)]) -> MailMeeting? {
        func get(_ name: String) -> String? { fields.first { $0.0 == name }?.1 }
        if let status = get("STATUS"), status.caseInsensitiveCompare("CANCELLED") == .orderedSame { return nil }
        func time(_ name: String) -> Date? {
            guard let value = get(name) else { return nil }
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "en_US_POSIX")
            if value.hasSuffix("Z") {
                formatter.timeZone = TimeZone(identifier: "UTC")
                formatter.dateFormat = "yyyyMMdd'T'HHmmss"
                return formatter.date(from: String(value.dropLast()))
            }
            if !value.contains("T") {
                formatter.timeZone = .current
                formatter.dateFormat = "yyyyMMdd"
                return formatter.date(from: value)
            }
            formatter.dateFormat = "yyyyMMdd'T'HHmmss"
            if let zone = get(name + "-TZID") {
                // 不认识的时区（比如 Windows 的时区名）：不猜。
                guard let tz = TimeZone(identifier: zone) else { return nil }
                formatter.timeZone = tz
            } else {
                formatter.timeZone = .current
            }
            return formatter.date(from: value)
        }
        guard let start = time("DTSTART") else { return nil }
        let allDay = !(get("DTSTART") ?? "").contains("T")
        var end = time("DTEND").flatMap { $0 > start ? $0 : nil }
        if end == nil && allDay {
            end = Calendar.current.date(byAdding: .day, value: 1, to: Calendar.current.startOfDay(for: start))
        }
        let summary = get("SUMMARY").map(unescape) ?? ""
        return MailMeeting(title: summary.isEmpty ? "会议" : summary, start: start, end: end, allDay: allDay, uid: get("UID") ?? "")
    }

    /// iCalendar 转义：`\n` → 空格，`\,` `\;` `\\` → 原字符。
    static func unescape(_ value: String) -> String {
        var out = ""
        var escaping = false
        for ch in value {
            if escaping {
                out.append(ch == "n" || ch == "N" ? " " : ch)
                escaping = false
            } else if ch == "\\" {
                escaping = true
            } else {
                out.append(ch)
            }
        }
        return out.trimmingCharacters(in: .whitespaces)
    }
}

/// 验证码的显示保护：过一段时间自动遮住（只是不显示，不代表验证码已经失效）。移植自岛仔 mail_privacy.rs。
enum MailPrivacy {
    private static let lifetimePattern = try! NSRegularExpression(
        pattern: #"(?:有效(?:时间|期)?(?:为|是)?\s*[:：]?\s*|valid\s+for\s+|expires?\s+in\s+)([0-9]{1,3})\s*(秒(?:钟)?|分钟|小时|seconds?|minutes?|hours?)|([0-9]{1,3})\s*(秒(?:钟)?|分钟|小时)\s*(?:内有效|后失效)"#,
        options: [.caseInsensitive]
    )

    /// 只认和验证码在同一句里、明确写出的有效期（「有效期为30秒」「valid for 5 minutes」）。
    /// 绝对日期、会员有效期、前后矛盾或含糊的说法都不算，返回 nil。
    static func explicitLifetime(subject: String, body: String, code: String) -> Int? {
        guard !code.isEmpty else { return nil }
        let separators = CharacterSet(charactersIn: "。!！\n;；")
        var values: [Int] = []
        let allowedGaps: Set<String> = ["", "的", "is", "will", "该验证码", "此验证码", "验证码", "this code is", "请于", "请在"]
        let trim = CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: ",，:：.。"))
        for sentence in subject.components(separatedBy: separators) + body.components(separatedBy: separators) {
            guard sentence.count <= 240, sentence.contains(code) else { continue }
            let lower = sentence.lowercased()
            guard sentence.contains("验证码") || lower.contains("verification code") || lower.contains("one-time") || lower.contains("otp") else { continue }
            let ns = sentence as NSString
            for match in lifetimePattern.matches(in: sentence, range: NSRange(location: 0, length: ns.length)) {
                let before = ns.substring(to: match.range.location)
                guard let codeRange = before.range(of: code, options: .backwards) else { continue }
                let gap = String(before[codeRange.upperBound...]).trimmingCharacters(in: trim).lowercased()
                // 隔着别的话（「会员有效期」）的不是验证码的有效期。
                guard allowedGaps.contains(gap) else { return nil }
                let numberRange = match.range(at: 1).location != NSNotFound ? match.range(at: 1) : match.range(at: 3)
                let unitRange = match.range(at: 2).location != NSNotFound ? match.range(at: 2) : match.range(at: 4)
                guard numberRange.location != NSNotFound, unitRange.location != NSNotFound,
                      let n = Int(ns.substring(with: numberRange)) else { return nil }
                let unit = ns.substring(with: unitRange).lowercased()
                let multiplier = unit.hasPrefix("分") || unit.hasPrefix("minute") ? 60 : (unit.hasPrefix("小") || unit.hasPrefix("hour") ? 3600 : 1)
                let seconds = n * multiplier
                guard seconds > 0, seconds <= 3600 else { return nil }
                values.append(seconds)
            }
        }
        guard let first = values.first, values.allSatisfy({ $0 == first }) else { return nil }
        return first
    }

    /// 把文字里的验证码换成「••••••」。全角数字、中间夹着空格、短横、零宽字符的写法也遮住。
    static func mask(_ text: String, code: String) -> String {
        guard !code.isEmpty else { return text }
        let pieces = code.unicodeScalars.filter { $0.isASCII && CharacterSet.alphanumerics.contains($0) }.map { scalar -> String in
            let wide = Unicode.Scalar(scalar.value + 0xFEE0).map { String(Character($0)) } ?? ""
            return "[" + String(Character(scalar)) + wide + "]"
        }
        guard !pieces.isEmpty else { return text.replacingOccurrences(of: code, with: "••••••") }
        let pattern = pieces.joined(separator: #"[\s\-\x{FF0D}\x{200B}\x{200C}\x{200D}\x{FEFF}\x{2060}]*"#)
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else {
            return text.replacingOccurrences(of: code, with: "••••••")
        }
        return regex.stringByReplacingMatches(in: text, range: NSRange(text.startIndex..., in: text), withTemplate: "••••••")
    }

    /// 验证码现在要不要遮住。`limit` 是设置里的秒数（0 = 不遮）；邮件写了更短的有效期时按邮件的。
    /// 启动时读到的旧邮件一开始就遮住；新到的从收到算起，过了时间再遮。点一下显示 15 秒，之后照样遮住。
    static func hidden(_ item: MailItem, now: Date, limit: Int, revealedUntil: Date?) -> Bool {
        guard limit > 0, item.code != nil else { return false }
        if let revealedUntil, now < revealedUntil { return false }
        guard item.arrivedNew else { return true }
        return age(item, now: now) >= Double(effectiveLimit(item, limit: limit))
    }

    static func effectiveLimit(_ item: MailItem, limit: Int) -> Int {
        min(max(limit, 15), 300, item.codeLifetime ?? Int.max)
    }

    static func age(_ item: MailItem, now: Date) -> TimeInterval {
        max(0, item.seenAt.timeIntervalSince(item.date)) + max(0, now.timeIntervalSince(item.seenAt))
    }

    /// 下一次「遮住 / 显示」切换的时刻，阅读窗口在那一刻刷新一次就行。
    static func nextChange(_ item: MailItem, now: Date, limit: Int, revealedUntil: Date?) -> Date? {
        guard limit > 0, item.code != nil else { return nil }
        if let revealedUntil, now < revealedUntil { return revealedUntil }
        guard item.arrivedNew else { return nil }
        let remaining = Double(effectiveLimit(item, limit: limit)) - age(item, now: now)
        return remaining > 0 ? now.addingTimeInterval(remaining) : nil
    }
}

/// 同步到邮箱服务器的整理操作：每次单独开一条连接，可写打开文件夹，做完立刻退出。
/// 移植自岛仔 mail_manage.rs：先核对 UIDVALIDITY 和邮件还在不在，回收站只用服务器列出的文件夹，不猜也不新建。
enum MailOps {
    struct Failure: Error {
        let message: String
        init(_ message: String) { self.message = message }
    }

    static func describe(_ error: Error, _ context: String) -> String {
        if let failure = error as? Failure { return failure.message }
        if let imap = error as? IMAPError {
            switch imap {
            case .rejected: return "\(context)：服务器拒绝了这个操作"
            case .auth(let reason): return reason
            default: return "\(context)：连接中断，请稍后确认结果"
            }
        }
        return "\(context)：\(error.localizedDescription)"
    }

    private static func withSession<T>(_ account: MailAccount, _ body: (IMAPConnection) async throws -> T) async throws -> T {
        guard let password = Keychain.load(account.id) else { throw Failure("钥匙串里没有找到 \(account.email) 的授权码") }
        let connection = try await MailWorker.connect(account, password: password)
        do {
            let value = try await body(connection)
            await connection.logout()
            return value
        } catch {
            connection.close()
            throw error
        }
    }

    /// 回收站：先找服务器标了 \Trash 的文件夹，再按常见名字找（只用服务器实际列出的）。
    /// 不认「垃圾箱」：QQ 邮箱的「垃圾箱」是垃圾邮件，不是回收站。
    static func trashFolder(_ connection: IMAPConnection) async throws -> String {
        let entries = try await connection.list().filter { $0.selectable }
        if let special = entries.first(where: { $0.attributes.contains { $0.caseInsensitiveCompare("\\Trash") == .orderedSame } }) {
            return special.name
        }
        var aliases = ["Trash", "Deleted Messages", "Deleted Items", "INBOX.Trash", "INBOX/Trash", "[Gmail]/Trash", "[Google Mail]/Trash"]
        for name in ["已删除", "已删除邮件", "废纸篓", "废件箱"] {
            aliases.append(IMAPConnection.modifiedUTF7(name))
            aliases.append(name)
        }
        for alias in aliases {
            if let hit = entries.first(where: { $0.name.caseInsensitiveCompare(alias) == .orderedSame }) { return hit.name }
        }
        throw Failure("没有找到这个邮箱的回收站，请先在邮箱客户端确认回收站文件夹")
    }

    private static func open(_ connection: IMAPConnection, _ name: String, validity: UInt32) async throws {
        let box = try await connection.select(name)
        guard let current = box.uidValidity, current > 0 else { throw Failure("邮箱没有提供稳定的邮件标识，暂时不能整理") }
        guard current == validity else { throw Failure("邮件列表已经变化，请稍后重试") }
    }

    private static func requireMessage(_ connection: IMAPConnection, _ uid: UInt32) async throws {
        guard uid > 0 else { throw Failure("邮件标识无效") }
        guard try await connection.uidSearch("UID \(uid)").contains(uid) else {
            throw Failure("这封邮件已经被其他客户端移走了")
        }
    }

    static func setSeen(account: MailAccount, validity: UInt32, uids: [UInt32], seen: Bool) async throws {
        try await withSession(account) { connection in
            try await open(connection, "INBOX", validity: validity)
            let sorted = uids.sorted()
            var index = 0
            while index < sorted.count {
                let batch = sorted[index..<min(index + 200, sorted.count)]
                let set = batch.map { String($0) }.joined(separator: ",")
                try await connection.command("UID STORE \(set) \(seen ? "+" : "-")FLAGS.SILENT (\\Seen)")
                index += 200
            }
        }
    }

    /// 移到回收站，返回回收站名称。服务器不支持 MOVE 时不做「复制 + 删除」，免得中途失败丢信。
    static func moveToTrash(account: MailAccount, validity: UInt32, uid: UInt32) async throws -> String {
        try await withSession(account) { connection in
            guard connection.capabilities.contains("MOVE") else {
                throw Failure("这个邮箱不支持安全移动邮件（MOVE）。可以关掉「同步邮件操作到邮箱」在本机整理，或者到邮箱客户端里删除")
            }
            let trash = try await trashFolder(connection)
            try await open(connection, "INBOX", validity: validity)
            try await requireMessage(connection, uid)
            _ = try await connection.uidMove(uid, to: trash)
            return trash
        }
    }

    /// 从回收站移回收件箱，返回它在收件箱里的新 UID（服务器支持 UIDPLUS 时）。
    static func restore(account: MailAccount, validity: UInt32, uid: UInt32) async throws -> UInt32? {
        try await withSession(account) { connection in
            guard connection.capabilities.contains("MOVE") else {
                throw Failure("这个邮箱不支持安全移动邮件（MOVE），请到邮箱客户端里恢复")
            }
            let trash = try await trashFolder(connection)
            try await open(connection, trash, validity: validity)
            try await requireMessage(connection, uid)
            return try await connection.uidMove(uid, to: "INBOX")
        }
    }

    /// 读回收站里最近的邮件（只读打开）。
    static func loadTrash(account: MailAccount, limit: Int = 20) async throws -> [MailItem] {
        try await withSession(account) { connection in
            let trash = try await trashFolder(connection)
            let box = try await connection.examine(trash)
            guard let validity = box.uidValidity, box.exists > 0 else { return [] }
            let uids: [UInt32]
            if let next = box.uidNext, next > 1 {
                uids = try await connection.uidSearch("UID \(next > 300 ? next - 300 : 1):*")
            } else {
                uids = try await connection.uidSearch("ALL")
            }
            var items: [MailItem] = []
            for uid in uids.suffix(limit).reversed() {
                guard let message = try await connection.fetch(uid: uid) else { continue }
                items.append(MailWorker.makeItem(account: account, message: message, validity: validity, inTrash: true, arrivedNew: false))
            }
            return items
        }
    }

    /// 显示用的文件夹名。
    static func displayName(_ folder: String) -> String {
        let decoded = IMAPConnection.decodeModifiedUTF7(folder)
        return decoded.split(whereSeparator: { $0 == "/" || $0 == "." }).last.map(String.init) ?? decoded
    }
}
