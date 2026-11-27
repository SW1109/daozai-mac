import AppKit
import Foundation
import SQLite3

/// 读取「信息」里的短信验证码（iPhone 开启「短信转发」后，短信会同步到 Mac）。
///
/// 只读打开 ~/Library/Messages/chat.db，每 2 秒查一次新消息；不写入、不上传。
/// macOS 把这个文件放在隐私保护范围内，需要在「系统设置 → 隐私与安全性 → 完全磁盘访问权限」里允许岛仔
/// （用 make run 运行时是允许「终端」）。
final class MessagesWatcher: @unchecked Sendable {
    enum Status: Equatable {
        case off
        case needsAccess
        case running
        case failed(String)
    }

    struct Message: Sendable {
        var rowID: Int64
        var sender: String
        var text: String
        var date: Date
    }

    var onStatus: (@MainActor (Status) -> Void)?
    /// (消息, 是否是新到的)。启动时会把最近 10 分钟内的消息以 isNew = false 交出来。
    var onMessage: (@MainActor (Message, Bool) -> Void)?

    static var databaseURL: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Messages/chat.db")
    }

    /// 打开「完全磁盘访问权限」设置页。
    static func openPrivacySettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles") {
            NSWorkspace.shared.open(url)
        }
    }

    private let queue = DispatchQueue(label: "daozai.messages")
    private var db: OpaquePointer?
    private var timer: DispatchSourceTimer?
    private var lastRowID: Int64 = 0
    private var running = false

    func start() {
        queue.async { [self] in
            guard !running else { return }
            running = true
            openAndPrime()
        }
    }

    func stop() {
        queue.async { [self] in
            running = false
            timer?.cancel()
            timer = nil
            closeDatabase()
            report(.off)
        }
    }

    // MARK: - 内部（都在 queue 上）

    private func openAndPrime() {
        guard running else { return }
        guard openDatabase() else {
            report(.needsAccess)
            // 用户可能稍后才去授权：每 5 秒重试一次。
            schedule(after: 5) { [weak self] in self?.openAndPrime() }
            return
        }
        guard let maxID = scalarInt("SELECT IFNULL(MAX(ROWID), 0) FROM message") else {
            closeDatabase()
            report(.needsAccess)
            schedule(after: 5) { [weak self] in self?.openAndPrime() }
            return
        }
        // 最近 10 分钟的消息静默交出，让「验证码」页一打开就有内容。
        let since = Self.appleTime(Date().addingTimeInterval(-600))
        var seen: Int64 = 0
        for message in query(after: max(0, maxID - 200), minDate: since, lastSeen: &seen) {
            deliver(message, isNew: false)
        }
        lastRowID = maxID
        report(.running)
        startPolling()
    }

    private func startPolling() {
        timer?.cancel()
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now() + 2, repeating: 2, leeway: .milliseconds(500))
        timer.setEventHandler { [weak self] in self?.poll() }
        timer.resume()
        self.timer = timer
    }

    private func poll() {
        guard running, db != nil else { return }
        var seen = lastRowID
        let messages = query(after: lastRowID, minDate: nil, lastSeen: &seen)
        // 没有正文的行（附件、已撤回）也要跳过，不然每次都会重读。
        lastRowID = max(lastRowID, seen)
        for message in messages {
            // 「信息」同步历史消息时也会插入新行：只把 10 分钟内的当作新到。
            deliver(message, isNew: Date().timeIntervalSince(message.date) < 600)
        }
    }

    private func schedule(after seconds: TimeInterval, _ work: @escaping () -> Void) {
        queue.asyncAfter(deadline: .now() + seconds) { [weak self] in
            guard let self, self.running else { return }
            work()
        }
    }

    private func openDatabase() -> Bool {
        closeDatabase()
        let path = Self.databaseURL.path
        guard FileManager.default.fileExists(atPath: path) else { return false }
        var handle: OpaquePointer?
        let uri = "file:\(path)?mode=ro"
        let flags = SQLITE_OPEN_READONLY | SQLITE_OPEN_URI | SQLITE_OPEN_NOMUTEX
        guard sqlite3_open_v2(uri, &handle, flags, nil) == SQLITE_OK, let handle else {
            sqlite3_close(handle)
            return false
        }
        sqlite3_busy_timeout(handle, 500)
        db = handle
        return true
    }

    private func closeDatabase() {
        if let db { sqlite3_close(db) }
        db = nil
    }

    private func scalarInt(_ sql: String) -> Int64? {
        guard let db else { return nil }
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK else { return nil }
        defer { sqlite3_finalize(statement) }
        guard sqlite3_step(statement) == SQLITE_ROW else { return nil }
        return sqlite3_column_int64(statement, 0)
    }

    private func query(after rowID: Int64, minDate: Int64?, lastSeen: inout Int64) -> [Message] {
        guard let db else { return [] }
        let sql = """
        SELECT m.ROWID, m.text, m.attributedBody, m.date, IFNULL(h.id, '')
        FROM message m LEFT JOIN handle h ON m.handle_id = h.ROWID
        WHERE m.ROWID > ? AND m.is_from_me = 0 AND (? IS NULL OR m.date >= ?)
        ORDER BY m.ROWID ASC LIMIT 50
        """
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK else {
            let message = String(cString: sqlite3_errmsg(db))
            report(message.contains("authorization") ? .needsAccess : .failed("读取「信息」失败：\(message)"))
            return []
        }
        defer { sqlite3_finalize(statement) }
        sqlite3_bind_int64(statement, 1, rowID)
        if let minDate {
            sqlite3_bind_int64(statement, 2, minDate)
            sqlite3_bind_int64(statement, 3, minDate)
        } else {
            sqlite3_bind_null(statement, 2)
            sqlite3_bind_null(statement, 3)
        }

        var out: [Message] = []
        while sqlite3_step(statement) == SQLITE_ROW {
            let id = sqlite3_column_int64(statement, 0)
            lastSeen = max(lastSeen, id)
            var text = ""
            if let raw = sqlite3_column_text(statement, 1) {
                text = String(cString: raw)
            }
            if text.isEmpty, let blob = sqlite3_column_blob(statement, 2) {
                let length = Int(sqlite3_column_bytes(statement, 2))
                text = Self.textFromAttributedBody(Data(bytes: blob, count: length)) ?? ""
            }
            let date = Self.date(fromApple: sqlite3_column_int64(statement, 3))
            let sender = sqlite3_column_text(statement, 4).map { String(cString: $0) } ?? ""
            guard !text.isEmpty else { continue }
            out.append(Message(rowID: id, sender: sender, text: text, date: date))
        }
        return out
    }

    private func deliver(_ message: Message, isNew: Bool) {
        DispatchQueue.main.async { [weak self] in
            MainActor.assumeIsolated { self?.onMessage?(message, isNew) }
        }
    }

    private func report(_ status: Status) {
        DispatchQueue.main.async { [weak self] in
            MainActor.assumeIsolated { self?.onStatus?(status) }
        }
    }

    // MARK: - 格式

    /// 「信息」的时间：自 2001-01-01 起的纳秒（旧系统是秒）。
    static func date(fromApple value: Int64) -> Date {
        let seconds = value > 10_000_000_000 ? Double(value) / 1_000_000_000 : Double(value)
        return Date(timeIntervalSinceReferenceDate: seconds)
    }

    static func appleTime(_ date: Date) -> Int64 {
        Int64(date.timeIntervalSinceReferenceDate * 1_000_000_000)
    }

    /// 新系统里正文常放在 attributedBody（NSAttributedString 的 typedstream 归档）里，text 列为空。
    /// 归档里字符串紧跟在「NSString」类名之后：跳过 5 个字节的类型信息，接着是长度（0x81 表示后跟 2 字节小端长度）和 UTF-8 正文。
    static func textFromAttributedBody(_ data: Data) -> String? {
        let bytes = [UInt8](data)
        let marker = [UInt8]("NSString".utf8)
        guard bytes.count > marker.count + 6 else { return nil }
        var found: Int?
        for i in 0...(bytes.count - marker.count) where bytes[i] == marker[0] {
            if Array(bytes[i..<(i + marker.count)]) == marker {
                found = i + marker.count
                break
            }
        }
        guard var cursor = found.map({ $0 + 5 }), cursor < bytes.count else { return nil }
        var length = Int(bytes[cursor])
        cursor += 1
        if length == 0x81 {
            guard cursor + 2 <= bytes.count else { return nil }
            length = Int(bytes[cursor]) | Int(bytes[cursor + 1]) << 8
            cursor += 2
        } else if length == 0x82 {
            guard cursor + 4 <= bytes.count else { return nil }
            length = Int(bytes[cursor]) | Int(bytes[cursor + 1]) << 8 | Int(bytes[cursor + 2]) << 16 | Int(bytes[cursor + 3]) << 24
            cursor += 4
        }
        guard length > 0, cursor + length <= bytes.count else { return nil }
        return String(data: Data(bytes[cursor..<(cursor + length)]), encoding: .utf8)
    }
}
