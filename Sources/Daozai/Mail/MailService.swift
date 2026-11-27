import Combine
import Foundation

struct MailItem: Identifiable, Equatable {
    var accountID: String
    var accountEmail: String
    var uid: UInt32
    var from: String
    var subject: String
    var date: Date
    var code: String?
    var summary: String
    /// 完整正文（纯文本，最多 2 万字），只在内存里，不写入磁盘。
    var body: String = ""
    /// 收到时服务器上是否已读。
    var serverSeen = false

    var id: String { "\(accountID)#\(uid)" }
}

enum MailStatus: Equatable {
    case off
    case connecting
    case ready
    case failed(String)
    case auth(String)

    var label: String {
        switch self {
        case .off: return "已暂停"
        case .connecting: return "连接中…"
        case .ready: return "已连接，等待新邮件"
        case .failed(let reason): return "\(reason)，稍后自动重试"
        case .auth(let reason): return reason
        }
    }

    var isProblem: Bool {
        switch self {
        case .failed, .auth: return true
        default: return false
        }
    }
}

/// 邮箱收信：每个账号一个后台任务，优先 IMAP IDLE 推送，不支持时 60 秒轮询。
/// 流程与岛仔 mail.rs 一致：只读打开收件箱、启动时静默读最近几封、之后只处理新到的；正文只在内存里解析。
@MainActor
final class MailService: ObservableObject {
    @Published private(set) var accounts: [MailAccount] = MailAccountStore.load()
    @Published private(set) var statuses: [String: MailStatus] = [:]
    @Published private(set) var recent: [MailItem] = []

    /// 新邮件到达（不含启动时静默读取的旧邮件）。验证码中心用。
    var onNewMail: ((MailItem) -> Void)?
    /// 新邮件到达，小岛用来弹「新邮件」提示。
    var onArrival: ((MailItem) -> Void)?

    /// 在岛仔里看过的邮件（只记在本机，不改服务器上的已读状态）。
    @Published private(set) var readIDs: Set<String> = Set(UserDefaults.standard.stringArray(forKey: "mailReadIDs") ?? [])
    /// 正在阅读的邮件。
    @Published var reading: MailItem?

    func isUnread(_ item: MailItem) -> Bool { !item.serverSeen && !readIDs.contains(item.id) }

    var unreadCount: Int { recent.filter { isUnread($0) }.count }

    func markRead(_ item: MailItem) {
        guard !readIDs.contains(item.id) else { return }
        readIDs.insert(item.id)
        saveRead()
    }

    func markUnread(_ item: MailItem) {
        guard readIDs.remove(item.id) != nil else { return }
        saveRead()
    }

    func markAllRead() {
        let ids = recent.filter { isUnread($0) }.map { $0.id }
        guard !ids.isEmpty else { return }
        readIDs.formUnion(ids)
        saveRead()
    }

    private func saveRead() {
        // 只留还在列表里的和最近的 500 条，文件不会越来越大。
        let current = Set(recent.map { $0.id })
        var kept = readIDs.filter { current.contains($0) }
        for id in readIDs where kept.count < 500 { kept.insert(id) }
        UserDefaults.standard.set(Array(kept), forKey: "mailReadIDs")
    }

    func open(_ item: MailItem) {
        markRead(item)
        reading = item
    }

    private var workers: [String: Task<Void, Never>] = [:]

    func start() {
        for account in accounts where account.enabled {
            startWorker(account)
        }
    }

    func stop() {
        workers.values.forEach { $0.cancel() }
        workers.removeAll()
    }

    // MARK: - 账号管理

    /// 先试连成功再保存；失败时抛出可直接展示的原因。
    func add(_ account: MailAccount, password: String) async throws {
        if let problem = account.validate() { throw IMAPError.unexpected(problem) }
        let secret = password.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: " ", with: "")
        guard !secret.isEmpty else { throw IMAPError.auth("请填写授权码") }
        try await MailWorker.probe(account, password: secret)
        if let error = Keychain.save(secret, for: account.id) { throw IMAPError.unexpected(error) }
        stopWorker(account.id)
        accounts.removeAll { $0.id == account.id }
        accounts.append(account)
        MailAccountStore.save(accounts)
        startWorker(account)
    }

    func remove(_ account: MailAccount) {
        stopWorker(account.id)
        Keychain.delete(account.id)
        accounts.removeAll { $0.id == account.id }
        recent.removeAll { $0.accountID == account.id }
        statuses[account.id] = nil
        MailAccountStore.save(accounts)
    }

    func setEnabled(_ enabled: Bool, for account: MailAccount) {
        guard let index = accounts.firstIndex(where: { $0.id == account.id }) else { return }
        accounts[index].enabled = enabled
        MailAccountStore.save(accounts)
        if enabled {
            startWorker(accounts[index])
        } else {
            stopWorker(account.id)
            statuses[account.id] = .off
        }
    }

    // MARK: - 后台任务

    private func startWorker(_ account: MailAccount) {
        stopWorker(account.id)
        statuses[account.id] = .connecting
        let id = account.id
        let report: @Sendable (MailWorker.Event) -> Void = { [weak self] event in
            Task { @MainActor [weak self] in
                self?.handle(event, account: id)
            }
        }
        workers[id] = Task.detached(priority: .utility) {
            let worker = MailWorker(account: account, report: report)
            await worker.run()
        }
    }

    private func stopWorker(_ id: String) {
        workers[id]?.cancel()
        workers[id] = nil
    }

    private func handle(_ event: MailWorker.Event, account id: String) {
        // 账号已删除或停用：丢弃迟到的事件。
        guard workers[id] != nil else { return }
        switch event {
        case .status(let status):
            statuses[id] = status
        case .mail(let item, let isNew):
            guard !recent.contains(where: { $0.id == item.id }) else { return }
            // 先通知新邮件，再写入列表：订阅列表的一方看到它时，它已经按「新到」处理过了。
            if isNew {
                onNewMail?(item)
                onArrival?(item)
            }
            var next = recent
            next.append(item)
            next.sort { $0.date > $1.date }
            if next.count > 40 { next.removeLast(next.count - 40) }
            recent = next
        }
    }
}

/// 一个账号的收信循环，运行在后台任务里。
struct MailWorker: Sendable {
    enum Event: Sendable {
        case status(MailStatus)
        case mail(MailItem, isNew: Bool)
    }

    let account: MailAccount
    let report: @Sendable (Event) -> Void

    /// 每批最多处理几封新邮件（与上游一致，避免一次涌入太多）。
    private static let batch = 5
    /// IDLE 一轮最长等待：很多家庭路由器会悄悄断开长时间无流量的连接。
    private static let idleWindow: TimeInterval = 4 * 60
    private static let pollInterval: TimeInterval = 60

    /// 添加账号时的试连：登录并打开收件箱后立即退出。
    static func probe(_ account: MailAccount, password: String) async throws {
        let connection = try await connect(account, password: password)
        _ = try await connection.examine()
        await connection.logout()
    }

    private static func connect(_ account: MailAccount, password: String) async throws -> IMAPConnection {
        let connection = IMAPConnection(host: account.host, port: account.port)
        do {
            try await connection.open()
            try await connection.greeting()
            if account.provider.needsID {
                do {
                    try await connection.identify()
                } catch IMAPError.rejected {
                    throw IMAPError.unexpected("服务器不接受 ID 命令")
                }
            }
            try await connection.login(username: account.username, password: password)
            return connection
        } catch {
            connection.close()
            throw error
        }
    }

    func run() async {
        var lastUID: UInt32?
        var lastValidity: UInt32?
        var failures = 0

        while !Task.isCancelled {
            report(.status(.connecting))
            guard let password = Keychain.load(account.id) else {
                report(.status(.auth("钥匙串里没有找到授权码，请删除后重新添加这个邮箱")))
                if await Self.sleep(Self.backoff(60, &failures)) { return }
                continue
            }

            let connectedAt = Date()
            var connection: IMAPConnection?
            do {
                let session = try await Self.connect(account, password: password)
                connection = session
                let box = try await session.examine()
                if box.uidValidity == nil || box.uidValidity != lastValidity { lastUID = nil }
                lastValidity = box.uidValidity

                if let last = lastUID {
                    lastUID = try await fetchNew(session, after: last)
                } else {
                    lastUID = try await readRecent(session, box: box)
                }
                report(.status(.ready))

                var idleSupported = session.capabilities.contains("IDLE")
                while !Task.isCancelled {
                    if idleSupported {
                        do {
                            _ = try await session.idle(maxWait: Self.idleWindow)
                        } catch IMAPError.rejected {
                            // 服务器明确拒绝推送：本次连接改为轮询。
                            idleSupported = false
                            continue
                        }
                    } else {
                        if await Self.sleep(Self.pollInterval) { break }
                        try await session.command("NOOP")
                    }
                    if Task.isCancelled { break }
                    lastUID = try await fetchNew(session, after: lastUID ?? 0)
                }
                await session.logout()
                return
            } catch is CancellationError {
                connection?.close()
                return
            } catch let error as IMAPError {
                connection?.close()
                if Task.isCancelled { return }
                if case .auth(let reason) = error {
                    report(.status(.auth(reason)))
                    // 授权码不对时重试也没用，等久一点，避免被服务器风控。
                    if await Self.sleep(Self.backoff(300, &failures)) { return }
                    continue
                }
                report(.status(.failed(error.message)))
            } catch {
                connection?.close()
                if Task.isCancelled { return }
                report(.status(.failed(error.localizedDescription)))
            }

            if Date().timeIntervalSince(connectedAt) >= 60 { failures = 0 }
            if await Self.sleep(Self.backoff(10, &failures)) { return }
        }
    }

    /// 启动时静默读最近 10 封，用于「邮件」「验证码」页显示；返回当前最大 UID。
    private func readRecent(_ session: IMAPConnection, box: IMAPConnection.Mailbox) async throws -> UInt32 {
        let uids: [UInt32]
        if let next = box.uidNext, next > 1 {
            let from = next > 200 ? next - 200 : 1
            uids = try await session.uidSearch("UID \(from):*")
        } else {
            uids = try await session.uidSearch("ALL")
        }
        let reportedLast: UInt32 = (box.uidNext ?? 0) > 0 ? box.uidNext! - 1 : 0
        let maxUID = max(uids.last ?? 0, reportedLast)
        for uid in uids.suffix(10) {
            if let item = try await read(session, uid: uid) {
                report(.mail(item, isNew: false))
            }
        }
        return maxUID
    }

    private func fetchNew(_ session: IMAPConnection, after last: UInt32) async throws -> UInt32 {
        // 「last+1:*」在没有新邮件时也会返回最后一封，要再过滤一次。
        let uids = try await session.uidSearch("UID \(last &+ 1):*").filter { $0 > last }
        var newest = last
        for uid in uids.prefix(Self.batch) {
            if let item = try await read(session, uid: uid) {
                report(.mail(item, isNew: true))
            }
            newest = max(newest, uid)
        }
        if uids.count > Self.batch, let maxUID = uids.last {
            newest = max(newest, maxUID)
        }
        return newest
    }

    private func read(_ session: IMAPConnection, uid: UInt32) async throws -> MailItem? {
        guard let message = try await session.fetch(uid: uid) else { return nil }
        let parsed = MIME.parse(message.raw)
        return MailItem(
            accountID: account.id,
            accountEmail: account.email,
            uid: uid,
            from: parsed.from.isEmpty ? account.email : parsed.from,
            subject: parsed.subject.isEmpty ? "（无主题）" : parsed.subject,
            date: message.date ?? Date(),
            code: parsed.code,
            summary: parsed.summary,
            body: String(parsed.body.prefix(20000)),
            serverSeen: message.seen
        )
    }

    /// 退避：基础间隔 × 2^失败次数，最长 15 分钟。
    private static func backoff(_ base: TimeInterval, _ failures: inout Int) -> TimeInterval {
        let delay = min(base * pow(2, Double(min(failures, 6))), 900)
        failures += 1
        return delay
    }

    /// 可取消的等待；被取消时返回 true。
    private static func sleep(_ seconds: TimeInterval) async -> Bool {
        do {
            try await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
            return false
        } catch {
            return true
        }
    }
}
