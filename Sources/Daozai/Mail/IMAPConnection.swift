import Foundation
import Network

enum IMAPError: Error, Equatable {
    case timeout
    case closed(String)
    /// 服务器明确拒绝（NO / BAD），连接仍可继续使用。
    case rejected(String)
    case auth(String)
    case unexpected(String)

    var message: String {
        switch self {
        case .timeout: return "连接超时"
        case .closed(let reason): return reason
        case .rejected(let reason): return "服务器拒绝：\(reason)"
        case .auth(let reason): return reason
        case .unexpected(let reason): return "服务器响应异常：\(reason)"
        }
    }
}

/// 一条 IMAP 响应。字面量（`{123}\r\n` 后面跟的原始字节）单独放在 `literals` 里。
struct IMAPResponse {
    var line: String
    var literals: [Data]
}

/// 最小可用的 IMAP over TLS 客户端：只实现岛仔收验证码用得到的命令。
///
/// 证书严格校验（系统默认），不支持明文与 STARTTLS，与岛仔 Windows 版一致。
/// 收到的数据由一个常驻接收循环写入缓冲区，读取方按「一行」或「N 个字节」等待，带超时。
final class IMAPConnection: @unchecked Sendable {
    private let connection: NWConnection
    private let queue = DispatchQueue(label: "daozai.imap")
    private var buffer = Data()
    private var closedError: IMAPError?
    private var waiter: (() -> Bool)?
    private var waiterID = 0
    private var tagCounter = 0
    private(set) var capabilities: Set<String> = []

    init(host: String, port: UInt16) {
        let tls = NWProtocolTLS.Options()
        let tcp = NWProtocolTCP.Options()
        tcp.connectionTimeout = 15
        tcp.enableKeepalive = true
        tcp.keepaliveIdle = 60
        let parameters = NWParameters(tls: tls, tcp: tcp)
        connection = NWConnection(
            host: NWEndpoint.Host(host),
            port: NWEndpoint.Port(rawValue: port) ?? 993,
            using: parameters
        )
    }

    deinit {
        connection.cancel()
    }

    // MARK: - 连接

    func open(timeout: TimeInterval = 20) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            queue.async { [self] in
                var finished = false
                func finish(_ result: Result<Void, Error>) {
                    guard !finished else { return }
                    finished = true
                    continuation.resume(with: result)
                }
                connection.stateUpdateHandler = { [weak self] state in
                    guard let self else { return }
                    switch state {
                    case .ready:
                        finish(.success(()))
                        self.receive()
                    case .waiting(let error):
                        // 没有网络或被拒绝：不在这里无限等待，交给上层退避重连。
                        let reason = Self.describe(error)
                        finish(.failure(IMAPError.closed(reason)))
                        self.fail(.closed(reason))
                        self.connection.cancel()
                    case .failed(let error):
                        let reason = Self.describe(error)
                        finish(.failure(IMAPError.closed(reason)))
                        self.fail(.closed(reason))
                    case .cancelled:
                        finish(.failure(IMAPError.closed("连接已关闭")))
                        self.fail(.closed("连接已关闭"))
                    default:
                        break
                    }
                }
                connection.start(queue: queue)
                queue.asyncAfter(deadline: .now() + timeout) { [weak self] in
                    guard !finished else { return }
                    finish(.failure(IMAPError.timeout))
                    self?.connection.cancel()
                }
            }
        }
    }

    func close() {
        connection.cancel()
    }

    private static func describe(_ error: NWError) -> String {
        switch error {
        case .tls(let status):
            return "TLS 握手失败（\(status)），请确认服务器地址和端口（一般是 993）"
        case .dns:
            return "找不到服务器，请检查服务器地址和网络"
        case .posix(let code):
            switch code {
            case .ECONNREFUSED: return "服务器拒绝连接，请检查端口"
            case .ETIMEDOUT: return "连接超时"
            case .ENETUNREACH, .ENETDOWN: return "网络不可用"
            default: return "网络错误：\(code)"
            }
        default:
            return "网络错误：\(error.localizedDescription)"
        }
    }

    // MARK: - 接收

    private func receive() {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 256 * 1024) { [weak self] data, _, isComplete, error in
            guard let self else { return }
            if let data, !data.isEmpty {
                self.buffer.append(data)
                self.pump()
            }
            if let error {
                self.fail(.closed(Self.describe(error)))
                return
            }
            if isComplete {
                self.fail(.closed("服务器关闭了连接"))
                return
            }
            self.receive()
        }
    }

    private func fail(_ error: IMAPError) {
        if closedError == nil { closedError = error }
        pump()
    }

    private func pump() {
        if let waiter, waiter() {
            self.waiter = nil
        }
    }

    /// 等到 `extract` 能从缓冲区取出结果为止。超时只放弃这次等待，连接本身不受影响。
    private func wait<T>(timeout: TimeInterval, _ extract: @escaping (inout Data) -> T?) async throws -> T {
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<T, Error>) in
                queue.async { [self] in
                    let attempt: () -> Bool = { [unowned self] in
                        if let value = extract(&self.buffer) {
                            continuation.resume(returning: value)
                            return true
                        }
                        if let error = self.closedError {
                            continuation.resume(throwing: error)
                            return true
                        }
                        return false
                    }
                    if attempt() { return }
                    waiterID += 1
                    let id = waiterID
                    waiter = attempt
                    queue.asyncAfter(deadline: .now() + timeout) { [weak self] in
                        guard let self, self.waiterID == id, self.waiter != nil else { return }
                        self.waiter = nil
                        continuation.resume(throwing: IMAPError.timeout)
                    }
                }
            }
        } onCancel: { [weak self] in
            self?.connection.cancel()
        }
    }

    private func readLineData(timeout: TimeInterval) async throws -> Data {
        try await wait(timeout: timeout) { (buffer: inout Data) -> Data? in
            guard let newline = buffer.firstIndex(of: 0x0A) else {
                // 一行超过 1MB 视为异常。
                if buffer.count > 1024 * 1024 { buffer.removeAll() }
                return nil
            }
            var line = buffer.subdata(in: buffer.startIndex..<newline)
            buffer.removeSubrange(buffer.startIndex...newline)
            if line.last == 0x0D { line.removeLast() }
            return line
        }
    }

    private func readBytes(_ count: Int, timeout: TimeInterval) async throws -> Data {
        try await wait(timeout: timeout) { (buffer: inout Data) -> Data? in
            guard buffer.count >= count else { return nil }
            let chunk = buffer.subdata(in: buffer.startIndex..<(buffer.startIndex + count))
            buffer.removeSubrange(buffer.startIndex..<(buffer.startIndex + count))
            return chunk
        }
    }

    private static let literalSuffix = try! NSRegularExpression(pattern: #"\{(\d+)\+?\}$"#)

    func readResponse(timeout: TimeInterval = 30) async throws -> IMAPResponse {
        var text = ""
        var literals: [Data] = []
        while true {
            let piece = String(decoding: try await readLineData(timeout: timeout), as: UTF8.self)
            let range = NSRange(piece.startIndex..., in: piece)
            if let match = Self.literalSuffix.firstMatch(in: piece, range: range),
               let numberRange = Range(match.range(at: 1), in: piece),
               let count = Int(piece[numberRange]), count <= 32 * 1024 * 1024,
               let whole = Range(match.range, in: piece) {
                text += String(piece[..<whole.lowerBound])
                text += "{\(literals.count)}"
                literals.append(try await readBytes(count, timeout: max(timeout, 60)))
                continue
            }
            text += piece
            return IMAPResponse(line: text, literals: literals)
        }
    }

    // MARK: - 发送

    func send(_ text: String) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            connection.send(content: Data(text.utf8), completion: .contentProcessed { error in
                if let error {
                    continuation.resume(throwing: IMAPError.closed(Self.describe(error)))
                } else {
                    continuation.resume()
                }
            })
        }
    }

    private func nextTag() -> String {
        tagCounter += 1
        return String(format: "D%03d", tagCounter)
    }

    /// 发一条带标签的命令，返回期间收到的所有未标记响应。NO / BAD 抛 `rejected`。
    @discardableResult
    func command(_ text: String, timeout: TimeInterval = 30) async throws -> [IMAPResponse] {
        try await commandWithStatus(text, timeout: timeout).untagged
    }

    /// 同 `command`，另外返回带标签的那行 OK（有些服务器把 COPYUID 之类的回执放在这里）。
    func commandWithStatus(_ text: String, timeout: TimeInterval = 30) async throws -> (untagged: [IMAPResponse], status: String) {
        let tag = nextTag()
        try await send("\(tag) \(text)\r\n")
        var untagged: [IMAPResponse] = []
        while true {
            let response = try await readResponse(timeout: timeout)
            if response.line.hasPrefix(tag + " ") {
                let status = response.line.dropFirst(tag.count + 1)
                if status.uppercased().hasPrefix("OK") { return (untagged, String(status)) }
                throw IMAPError.rejected(String(status.drop(while: { $0 != " " }).dropFirst()))
            }
            untagged.append(response)
        }
    }

    // MARK: - 会话

    func greeting() async throws {
        let response = try await readResponse(timeout: 20)
        let upper = response.line.uppercased()
        if upper.hasPrefix("* BYE") { throw IMAPError.closed("服务器拒绝连接") }
        guard upper.hasPrefix("* OK") || upper.hasPrefix("* PREAUTH") else {
            throw IMAPError.unexpected("问候异常")
        }
        parseCapabilities(response.line)
    }

    /// 163 / 126 在 LOGIN 之前必须发 RFC 2971 的 ID，否则会被判 Unsafe Login。
    func identify() async throws {
        try await command(#"ID ("name" "daozai" "version" "\#(AppVersion.short)" "vendor" "daozai" "os" "macOS")"#)
    }

    func login(username: String, password: String) async throws {
        do {
            let untagged = try await command("LOGIN \(Self.quote(username)) \(Self.quote(password))")
            untagged.forEach { parseCapabilities($0.line) }
        } catch IMAPError.rejected {
            throw IMAPError.auth("登录被拒绝：请确认填的是授权码 / 应用专用密码（不是登录密码），并已在网页版开启 IMAP")
        }
        // 登录后能力可能变化（例如才出现 IDLE）。
        if let untagged = try? await command("CAPABILITY") {
            untagged.forEach { parseCapabilities($0.line) }
        }
    }

    struct Mailbox {
        var exists = 0
        var uidValidity: UInt32?
        var uidNext: UInt32?
    }

    /// 只读打开收件箱：任何操作都不会改变已读状态。
    func examine(_ name: String = "INBOX") async throws -> Mailbox {
        try await openMailbox("EXAMINE", name)
    }

    /// 可写打开：只在用户打开「同步邮件操作到邮箱」后整理邮件时用，用完马上退出。
    func select(_ name: String = "INBOX") async throws -> Mailbox {
        try await openMailbox("SELECT", name)
    }

    private func openMailbox(_ verb: String, _ name: String) async throws -> Mailbox {
        let untagged = try await command("\(verb) \(Self.quote(name))")
        var box = Mailbox()
        for response in untagged {
            let line = response.line.uppercased()
            if let value = Self.number(after: "UIDVALIDITY ", in: line) { box.uidValidity = UInt32(exactly: value) }
            if let value = Self.number(after: "UIDNEXT ", in: line) { box.uidNext = UInt32(exactly: value) }
            if line.hasSuffix(" EXISTS"), let value = Int(line.dropFirst(2).prefix { $0.isNumber }) { box.exists = value }
        }
        return box
    }

    func uidSearch(_ criteria: String) async throws -> [UInt32] {
        let untagged = try await command("UID SEARCH \(criteria)")
        var uids: [UInt32] = []
        for response in untagged where response.line.uppercased().hasPrefix("* SEARCH") {
            uids += response.line.dropFirst(8).split(separator: " ").compactMap { UInt32($0) }
        }
        return uids.sorted()
    }

    struct Message {
        var uid: UInt32
        var date: Date?
        var raw: Data
        /// 服务器上是否已读（\Seen 标记）。岛仔只读打开收件箱，不会改动它。
        var seen = false
    }

    /// 取一封邮件的前 256KB（不标记已读）。正文和头部在前面，大附件不会整份下载。
    func fetch(uid: UInt32) async throws -> Message? {
        let untagged: [IMAPResponse]
        do {
            untagged = try await command("UID FETCH \(uid) (UID FLAGS INTERNALDATE BODY.PEEK[]<0.262144>)", timeout: 60)
        } catch IMAPError.rejected {
            // 少数服务器不支持部分读取。
            untagged = try await command("UID FETCH \(uid) (UID FLAGS INTERNALDATE BODY.PEEK[])", timeout: 90)
        }
        for response in untagged where response.line.uppercased().contains(" FETCH ") {
            guard let raw = response.literals.first else { continue }
            let line = response.line
            let found = Self.number(after: "UID ", in: line.uppercased()).flatMap { UInt32(exactly: $0) } ?? uid
            guard found == uid else { continue }
            return Message(uid: uid, date: Self.internalDate(in: line), raw: raw, seen: line.uppercased().contains("\\SEEN"))
        }
        return nil
    }

    // MARK: - 整理（同步到服务器）

    struct ListEntry: Equatable {
        /// 服务器上的原始名称（修改版 UTF-7），命令里原样使用。
        var name: String
        var attributes: [String]

        var selectable: Bool {
            !attributes.contains { $0.caseInsensitiveCompare("\\Noselect") == .orderedSame || $0.caseInsensitiveCompare("\\NonExistent") == .orderedSame }
        }
    }

    func list() async throws -> [ListEntry] {
        let untagged = try await command(#"LIST "" "*""#)
        return untagged.compactMap { Self.parseList($0) }
    }

    /// `* LIST (\HasNoChildren \Trash) "/" "Deleted Messages"`；名称也可能是不带引号的单词或字面量。
    static func parseList(_ response: IMAPResponse) -> ListEntry? {
        var rest = Substring(response.line)
        guard rest.uppercased().hasPrefix("* LIST ") else { return nil }
        rest = rest.dropFirst(7)
        guard rest.first == "(", let close = rest.firstIndex(of: ")") else { return nil }
        let attributes = rest[rest.index(after: rest.startIndex)..<close].split(separator: " ").map(String.init)
        rest = rest[rest.index(after: close)...].drop(while: { $0 == " " })
        // 层级分隔符："/"、"." 或 NIL。
        if rest.first == "\"" {
            guard let (_, after) = quoted(rest) else { return nil }
            rest = after
        } else if rest.uppercased().hasPrefix("NIL") {
            rest = rest.dropFirst(3)
        } else {
            return nil
        }
        rest = rest.drop(while: { $0 == " " })
        let name: String
        if rest.first == "\"" {
            guard let (value, _) = quoted(rest) else { return nil }
            name = value
        } else if rest.first == "{", let end = rest.firstIndex(of: "}"),
                  let index = Int(rest[rest.index(after: rest.startIndex)..<end]), response.literals.indices.contains(index) {
            name = String(decoding: response.literals[index], as: UTF8.self)
        } else {
            name = String(rest).trimmingCharacters(in: .whitespaces)
        }
        guard !name.isEmpty else { return nil }
        return ListEntry(name: name, attributes: attributes)
    }

    /// 从开头的引号字符串里取值，返回值和剩下的部分。
    private static func quoted(_ text: Substring) -> (String, Substring)? {
        var value = ""
        var index = text.index(after: text.startIndex)
        var escaped = false
        while index < text.endIndex {
            let ch = text[index]
            if escaped {
                value.append(ch)
                escaped = false
            } else if ch == "\\" {
                escaped = true
            } else if ch == "\"" {
                return (value, text[text.index(after: index)...])
            } else {
                value.append(ch)
            }
            index = text.index(after: index)
        }
        return nil
    }

    /// 移动一封邮件。服务器支持 UIDPLUS 时返回它在目标文件夹里的新 UID。
    func uidMove(_ uid: UInt32, to mailbox: String) async throws -> UInt32? {
        let result = try await commandWithStatus("UID MOVE \(uid) \(Self.quote(mailbox))", timeout: 60)
        for line in result.untagged.map({ $0.line }) + [result.status] {
            if let destination = Self.copyUID(line) { return destination }
        }
        return nil
    }

    /// `[COPYUID 1234 5 77]` → 77。移动多封时目标是一个范围，这里只处理单封。
    static func copyUID(_ line: String) -> UInt32? {
        guard let range = line.range(of: "[COPYUID ", options: .caseInsensitive) else { return nil }
        let parts = line[range.upperBound...].prefix { $0 != "]" }.split(separator: " ")
        guard parts.count == 3 else { return nil }
        return UInt32(parts[2])
    }

    /// 读一组邮件的已读标记。不在结果里的说明已经被删除或移走了。
    func uidFetchFlags(_ uids: [UInt32]) async throws -> [UInt32: Bool] {
        guard !uids.isEmpty else { return [:] }
        let set = uids.map { String($0) }.joined(separator: ",")
        let untagged = try await command("UID FETCH \(set) (UID FLAGS)")
        var out: [UInt32: Bool] = [:]
        for response in untagged {
            let upper = response.line.uppercased()
            guard upper.contains(" FETCH "), let uid = Self.number(after: "UID ", in: upper).flatMap({ UInt32(exactly: $0) }) else { continue }
            if upper.contains("\\DELETED") { continue }
            out[uid] = upper.contains("\\SEEN")
        }
        return out
    }

    /// 文件夹名用的修改版 UTF-7（RFC 3501 §5.1.3）：非 ASCII 字符写成 &…- 。
    static func modifiedUTF7(_ text: String) -> String {
        var out = ""
        var pending: [UInt16] = []
        func flush() {
            guard !pending.isEmpty else { return }
            var bytes: [UInt8] = []
            for unit in pending { bytes.append(UInt8(unit >> 8)); bytes.append(UInt8(unit & 0xFF)) }
            let encoded = Data(bytes).base64EncodedString()
                .replacingOccurrences(of: "=", with: "")
                .replacingOccurrences(of: "/", with: ",")
            out += "&" + encoded + "-"
            pending.removeAll()
        }
        for scalar in text.unicodeScalars {
            if scalar.value >= 0x20 && scalar.value <= 0x7E {
                flush()
                out += scalar == "&" ? "&-" : String(scalar)
            } else {
                pending.append(contentsOf: Array(String(scalar).utf16))
            }
        }
        flush()
        return out
    }

    /// 修改版 UTF-7 → 显示用的文字。
    static func decodeModifiedUTF7(_ text: String) -> String {
        var out = ""
        var rest = Substring(text)
        while let amp = rest.firstIndex(of: "&") {
            out += rest[..<amp]
            let after = rest[rest.index(after: amp)...]
            guard let dash = after.firstIndex(of: "-") else { out += after; return out }
            let chunk = after[..<dash]
            if chunk.isEmpty {
                out += "&"
            } else {
                var b64 = chunk.replacingOccurrences(of: ",", with: "/")
                while b64.count % 4 != 0 { b64 += "=" }
                if let data = Data(base64Encoded: b64), data.count % 2 == 0 {
                    var units: [UInt16] = []
                    var i = 0
                    let bytes = [UInt8](data)
                    while i + 1 < bytes.count { units.append(UInt16(bytes[i]) << 8 | UInt16(bytes[i + 1])); i += 2 }
                    out += String(decoding: units, as: UTF16.self)
                } else {
                    out += "&" + chunk + "-"
                }
            }
            rest = after[after.index(after: dash)...]
        }
        out += rest
        return out
    }

    /// 推送等待：有新邮件返回 true，等满 `maxWait` 没动静返回 false。服务器不支持 IDLE 时抛 `rejected`。
    func idle(maxWait: TimeInterval) async throws -> Bool {
        let tag = nextTag()
        try await send("\(tag) IDLE\r\n")
        let first = try await readResponse(timeout: 30)
        if first.line.hasPrefix(tag + " ") {
            throw IMAPError.rejected(first.line)
        }
        var changed = Self.isNewMail(first.line)
        if !first.line.hasPrefix("+") && !changed {
            throw IMAPError.unexpected("IDLE 未进入等待")
        }
        let deadline = Date().addingTimeInterval(maxWait)
        while !changed {
            let remaining = deadline.timeIntervalSinceNow
            if remaining <= 0 { break }
            do {
                let response = try await readResponse(timeout: remaining)
                if Self.isNewMail(response.line) { changed = true }
                if response.line.uppercased().hasPrefix("* BYE") { throw IMAPError.closed("服务器结束了连接") }
            } catch IMAPError.timeout {
                break
            }
        }
        try await send("DONE\r\n")
        while true {
            let response = try await readResponse(timeout: 30)
            if response.line.hasPrefix(tag + " ") { break }
            if Self.isNewMail(response.line) { changed = true }
        }
        return changed
    }

    func logout() async {
        _ = try? await command("LOGOUT", timeout: 5)
        close()
    }

    // MARK: - 工具

    private static func isNewMail(_ line: String) -> Bool {
        let upper = line.uppercased()
        return upper.hasPrefix("* ") && (upper.hasSuffix(" EXISTS") || upper.hasSuffix(" RECENT"))
    }

    private func parseCapabilities(_ line: String) {
        let upper = line.uppercased()
        guard let range = upper.range(of: "CAPABILITY ") else { return }
        var rest = upper[range.upperBound...]
        if let end = rest.firstIndex(of: "]") { rest = rest[..<end] }
        capabilities.formUnion(rest.split(separator: " ").map(String.init))
    }

    static func quote(_ text: String) -> String {
        "\"" + text.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") + "\""
    }

    private static func number(after key: String, in text: String) -> UInt64? {
        guard let range = text.range(of: key) else { return nil }
        return UInt64(text[range.upperBound...].prefix { $0.isNumber })
    }

    private static let dateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "d-MMM-yyyy HH:mm:ss Z"
        return formatter
    }()

    private static func internalDate(in line: String) -> Date? {
        guard let range = line.range(of: "INTERNALDATE \"", options: .caseInsensitive) else { return nil }
        let rest = line[range.upperBound...]
        guard let end = rest.firstIndex(of: "\"") else { return nil }
        return dateFormatter.date(from: rest[..<end].trimmingCharacters(in: .whitespaces))
    }
}
