import Combine
import Foundation

struct MailItem: Identifiable, Equatable {
    var accountID: String
    var accountEmail: String
    var uid: UInt32
    var from: String
    var subject: String
    var date: Date
    /// IMAP 没给出可解析的收信时间时，展示仍可回退，日期筛选不能用回退值。
    var hasReceivedDate = true
    var code: String?
    var summary: String
    /// 完整正文（纯文本，最多 2 万字），只在内存里，不写入磁盘。
    var body: String = ""
    /// 服务器上是否已读（收到时读一次；同步模式下随服务器更新）。
    var serverSeen = false
    /// 所在文件夹的 UIDVALIDITY，整理时用来确认邮件列表没变。
    var validity: UInt32 = 0
    /// 在服务器回收站里（同步模式下的「回收站」列表）。
    var inTrash = false
    /// 运行期间新到的邮件（不是启动时静默读的旧邮件）。验证码遮挡按这个区分。
    var arrivedNew = false
    /// 岛仔读到这封邮件的时间。
    var seenAt = Date()
    /// 邮件里写明的验证码有效期（秒）。
    var codeLifetime: Int?
    /// 会议邀请。
    var meeting: MailMeeting?

    var id: String { inTrash ? "\(accountID)#trash#\(uid)" : "\(accountID)#\(uid)" }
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
    @Published private(set) var accounts: [MailAccount] = MailAccountStore.load() {
        didSet {
            if let id = accountFilter, !enabledAccounts.contains(where: { $0.id == id }) {
                accountFilter = nil
            }
        }
    }
    @Published private(set) var statuses: [String: MailStatus] = [:]
    @Published private(set) var recent: [MailItem] = []

    /// 新邮件到达（不含启动时静默读取的旧邮件）。验证码中心用。
    var onNewMail: ((MailItem) -> Void)?
    /// 新邮件到达，小岛用来弹「新邮件」提示。
    var onArrival: ((MailItem) -> Void)?

    /// 在岛仔里看过的邮件（只记在本机，不改服务器上的已读状态）。
    @Published private(set) var readIDs: Set<String> = Set(UserDefaults.standard.stringArray(forKey: "mailReadIDs") ?? [])
    /// 在本机标为未读的邮件（服务器上是已读的）。
    @Published private(set) var unreadIDs: Set<String> = Set(UserDefaults.standard.stringArray(forKey: "mailUnreadIDs") ?? [])
    /// 在本机移到回收站的邮件。
    @Published private(set) var localTrashIDs: Set<String> = Set(UserDefaults.standard.stringArray(forKey: "mailTrashIDs") ?? [])
    /// 正在阅读的邮件。
    @Published var reading: MailItem?

    // MARK: - 整理

    /// 「邮件」页正在看回收站。
    @Published var showTrash = false {
        didSet { if showTrash && !oldValue && syncToServer() { loadTrash() } }
    }
    /// 只看未读。
    @Published var unreadOnly = false
    @Published var accountFilter: String?
    @Published var receivedSince: Date?
    /// 邮件关键词检索（不持久化）。
    @Published var searchQuery = ""
    @Published var isSearching = false
    @Published private(set) var searchFocusRequest = 0
    /// 同步模式下从服务器读来的回收站。
    @Published private(set) var serverTrash: [MailItem] = []
    @Published private(set) var loadingTrash = false
    /// 正在和服务器同步的邮件。
    @Published private(set) var busy: Set<String> = []
    /// 一行操作结果（「已移到回收站」、出错原因），几秒后消失。
    @Published private(set) var notice: String?
    /// 点过「显示验证码」的邮件：到这个时间之前不遮。
    @Published private(set) var revealed: [String: Date] = [:]

    /// 设置里的「同步邮件操作到邮箱」。
    var syncToServer: () -> Bool = { false }
    /// 设置里的「验证码自动遮住」秒数（0 = 不遮）。
    var codeHideSeconds: () -> Int = { 0 }

    private var noticeWork: DispatchWorkItem?
    /// 刚从回收站恢复、马上会被收信任务当成新邮件读到的：不提示「新邮件」。
    private var restoredIDs: Set<String> = []
    private var restoredFingerprints: [(account: String, subject: String, until: Date)] = []

    /// 收件箱（本机模式下去掉本机回收站里的）。
    var inbox: [MailItem] {
        syncToServer() ? recent : recent.filter { !localTrashIDs.contains($0.id) }
    }

    var trashItems: [MailItem] {
        syncToServer() ? serverTrash : recent.filter { localTrashIDs.contains($0.id) }
    }

    var enabledAccounts: [MailAccount] { accounts.filter { $0.enabled } }

    func beginSearch() {
        isSearching = true
        searchFocusRequest += 1
    }

    func endSearch() {
        guard isSearching || !searchQuery.isEmpty else { return }
        isSearching = false
        searchQuery = ""
    }

    /// 空白分词、不区分大小写，在主题、发件人、摘要与验证码里全部命中才匹配。
    static func matchesQuery(_ item: MailItem, query: String) -> Bool {
        let keywords = query
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .split(whereSeparator: { $0.isWhitespace })
            .map { $0.lowercased() }
        guard !keywords.isEmpty else { return true }
        let haystack = "\(item.subject)\n\(item.from)\n\(item.summary)\n\(item.code ?? "")".lowercased()
        return keywords.allSatisfy { haystack.contains($0) }
    }

    /// 手动刷新当前页：回收站模式下重载服务器回收站，收件箱模式下立即重连已启用邮箱拉取新邮件。
    func refreshNow() {
        if showTrash && syncToServer() {
            loadTrash()
            return
        }
        let enabled = enabledAccounts
        guard !enabled.isEmpty else { return }
        for account in enabled {
            startWorker(account)
        }
        say("正在刷新邮箱…")
    }

    func matchesViewFilter(_ item: MailItem, calendar: Calendar = .current) -> Bool {
        if let accountFilter, item.accountID != accountFilter { return false }
        if !Self.matchesQuery(item, query: searchQuery) { return false }
        guard let receivedSince else { return true }
        return item.hasReceivedDate && item.date >= calendar.startOfDay(for: receivedSince)
    }

    /// 「邮件」页现在要列出的邮件。
    var visible: [MailItem] {
        let list = showTrash ? trashItems : inbox
        return list.filter { matchesViewFilter($0) && (!unreadOnly || isUnread($0)) }
    }

    func isUnread(_ item: MailItem) -> Bool {
        if !syncToServer() {
            if unreadIDs.contains(item.id) { return true }
            if readIDs.contains(item.id) { return false }
        }
        return !item.serverSeen
    }

    var unreadCount: Int { inbox.filter { matchesViewFilter($0) && isUnread($0) }.count }

    private var bulkReadAccount: String? {
        guard !showTrash, receivedSince == nil else { return nil }
        let enabled = enabledAccounts
        if let accountFilter { return enabled.first { $0.id == accountFilter }?.id }
        return enabled.count == 1 ? enabled.first?.id : nil
    }

    var canMarkAllRead: Bool {
        guard let account = bulkReadAccount else { return false }
        return inbox.contains { $0.accountID == account && isUnread($0) }
    }

    func markRead(_ item: MailItem) { setRead([item], true) }

    func markUnread(_ item: MailItem) { setRead([item], false) }

    func markAllRead() {
        // 同步模式会写入邮箱。即使入口状态刚变化，写操作也要重新检查范围。
        guard let account = bulkReadAccount else { return }
        setRead(inbox.filter { $0.accountID == account && isUnread($0) }, true)
    }

    func toggleRead(_ item: MailItem) { setRead([item], isUnread(item)) }

    private func setRead(_ items: [MailItem], _ read: Bool) {
        let targets = items.filter { isUnread($0) == read && !$0.inTrash }
        guard !targets.isEmpty else { return }
        if syncToServer() {
            serverSetSeen(targets, read)
            return
        }
        for item in targets {
            if read {
                unreadIDs.remove(item.id)
                readIDs.insert(item.id)
            } else {
                readIDs.remove(item.id)
                if item.serverSeen { unreadIDs.insert(item.id) }
            }
        }
        saveLocal()
    }

    /// 同步模式：先在界面上改过来，服务器失败再改回去。
    private func serverSetSeen(_ items: [MailItem], _ seen: Bool) {
        for (accountID, list) in Dictionary(grouping: items, by: { $0.accountID }) {
            guard let account = accounts.first(where: { $0.id == accountID }) else { continue }
            let validity = list[0].validity
            let same = list.filter { $0.validity == validity }
            let ids = Set(same.map { $0.id })
            let uids = same.map { $0.uid }
            updateSeen(ids, seen)
            busy.formUnion(ids)
            Task { [weak self] in
                do {
                    try await MailOps.setSeen(account: account, validity: validity, uids: uids, seen: seen)
                    self?.busy.subtract(ids)
                } catch {
                    guard let self else { return }
                    self.busy.subtract(ids)
                    self.updateSeen(ids, !seen)
                    self.say(MailOps.describe(error, seen ? "标为已读" : "标为未读"))
                }
            }
        }
    }

    private func updateSeen(_ ids: Set<String>, _ seen: Bool) {
        recent = recent.map { item in
            guard ids.contains(item.id) else { return item }
            var copy = item
            copy.serverSeen = seen
            return copy
        }
        if var item = reading, ids.contains(item.id) {
            item.serverSeen = seen
            reading = item
        }
    }

    /// 移到回收站。本机模式只在岛仔里隐藏；同步模式移到邮箱的回收站文件夹。
    func moveToTrash(_ item: MailItem) {
        guard !item.inTrash, !busy.contains(item.id) else { return }
        if !syncToServer() {
            localTrashIDs.insert(item.id)
            saveLocal()
            if reading?.id == item.id { reading = nil }
            say("已移到本机回收站，可以在「回收站」里恢复")
            return
        }
        guard let account = accounts.first(where: { $0.id == item.accountID }) else { return }
        busy.insert(item.id)
        Task { [weak self] in
            do {
                let trash = try await MailOps.moveToTrash(account: account, validity: item.validity, uid: item.uid)
                guard let self else { return }
                self.busy.remove(item.id)
                self.recent.removeAll { $0.id == item.id }
                if self.reading?.id == item.id { self.reading = nil }
                self.say("已移到邮箱的「\(MailOps.displayName(trash))」")
                if self.showTrash { self.loadTrash() }
            } catch {
                self?.busy.remove(item.id)
                self?.say(MailOps.describe(error, "移到回收站"))
            }
        }
    }

    /// 从回收站恢复到收件箱。
    func restore(_ item: MailItem) {
        guard !busy.contains(item.id) else { return }
        if !syncToServer() {
            guard localTrashIDs.remove(item.id) != nil else { return }
            saveLocal()
            say("已恢复到收件箱")
            return
        }
        guard item.inTrash, let account = accounts.first(where: { $0.id == item.accountID }) else { return }
        busy.insert(item.id)
        Task { [weak self] in
            do {
                let newUID = try await MailOps.restore(account: account, validity: item.validity, uid: item.uid)
                guard let self else { return }
                self.busy.remove(item.id)
                self.serverTrash.removeAll { $0.id == item.id }
                if self.reading?.id == item.id { self.reading = nil }
                if let newUID {
                    self.restoredIDs.insert("\(item.accountID)#\(newUID)")
                } else {
                    self.restoredFingerprints.append((item.accountID, item.subject, Date().addingTimeInterval(600)))
                }
                self.say("已恢复到收件箱")
            } catch {
                self?.busy.remove(item.id)
                self?.say(MailOps.describe(error, "恢复"))
            }
        }
    }

    /// 同步模式：读各个邮箱的回收站。
    func loadTrash() {
        guard syncToServer(), !loadingTrash else { return }
        let enabled = accounts.filter { $0.enabled }
        guard !enabled.isEmpty else { serverTrash = []; return }
        loadingTrash = true
        Task { [weak self] in
            var all: [MailItem] = []
            var problem: String?
            for account in enabled {
                do {
                    all += try await MailOps.loadTrash(account: account)
                } catch {
                    problem = problem ?? "\(account.email)：" + MailOps.describe(error, "读取回收站")
                }
            }
            guard let self else { return }
            self.serverTrash = all.sorted { $0.date > $1.date }
            self.loadingTrash = false
            if let problem { self.say(problem) }
        }
    }

    /// 切换「同步邮件操作到邮箱」时：回到收件箱，清掉另一种模式的回收站。
    func modeChanged() {
        showTrash = false
        serverTrash = []
        notice = nil
    }

    func say(_ text: String) {
        notice = text
        noticeWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated { self?.notice = nil }
        }
        noticeWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 4, execute: work)
    }

    // MARK: - 验证码遮挡

    func codeHidden(_ item: MailItem, now: Date = Date()) -> Bool {
        MailPrivacy.hidden(item, now: now, limit: codeHideSeconds(), revealedUntil: revealed[item.id])
    }

    func codeChange(_ item: MailItem, now: Date = Date()) -> Date? {
        MailPrivacy.nextChange(item, now: now, limit: codeHideSeconds(), revealedUntil: revealed[item.id])
    }

    /// 主动查看：显示 15 秒，之后照样遮住。
    func reveal(_ item: MailItem) {
        revealed[item.id] = Date().addingTimeInterval(15)
        revealed = revealed.filter { $0.value > Date() }
    }

    private func saveLocal() {
        // 只留还在列表里的和最近的几百条，文件不会越来越大。
        let current = Set(recent.map { $0.id })
        func trimmed(_ set: Set<String>, _ limit: Int) -> [String] {
            var kept = set.filter { current.contains($0) }
            for id in set where kept.count < limit { kept.insert(id) }
            return Array(kept)
        }
        UserDefaults.standard.set(trimmed(readIDs, 500), forKey: "mailReadIDs")
        UserDefaults.standard.set(trimmed(unreadIDs, 300), forKey: "mailUnreadIDs")
        UserDefaults.standard.set(trimmed(localTrashIDs, 300), forKey: "mailTrashIDs")
    }

    func open(_ item: MailItem) {
        if !item.inTrash { markRead(item) }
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
        case .mail(var item, let isNew):
            guard !recent.contains(where: { $0.id == item.id }) else { return }
            // 刚从回收站恢复回来的，不算新邮件。
            var announce = isNew
            if isNew {
                let now = Date()
                restoredFingerprints.removeAll { $0.until < now }
                if restoredIDs.remove(item.id) != nil {
                    announce = false
                } else if let index = restoredFingerprints.firstIndex(where: { $0.account == item.accountID && $0.subject == item.subject }) {
                    restoredFingerprints.remove(at: index)
                    announce = false
                }
            }
            item.arrivedNew = announce
            // 先通知新邮件，再写入列表：订阅列表的一方看到它时，它已经按「新到」处理过了。
            if announce {
                onNewMail?(item)
                onArrival?(item)
            }
            var next = recent
            next.append(item)
            next.sort { $0.date > $1.date }
            if next.count > 40 { next.removeLast(next.count - 40) }
            recent = next
        case .flags(let flags, let checked):
            let checkedSet = Set(checked)
            var changed = false
            var next: [MailItem] = []
            for item in recent {
                guard item.accountID == id, !item.inTrash, checkedSet.contains(item.uid) else {
                    next.append(item)
                    continue
                }
                guard let seen = flags[item.uid] else {
                    // 在别的客户端删掉或移走了。
                    changed = true
                    if reading?.id == item.id { reading = nil }
                    continue
                }
                if item.serverSeen != seen {
                    var copy = item
                    copy.serverSeen = seen
                    next.append(copy)
                    changed = true
                } else {
                    next.append(item)
                }
            }
            if changed { recent = next }
        }
    }
}

/// 一个账号的收信循环，运行在后台任务里。
struct MailWorker: Sendable {
    enum Event: Sendable {
        case status(MailStatus)
        case mail(MailItem, isNew: Bool)
        /// 收件箱里这些邮件现在的已读标记；`checked` 里有、结果里没有的已经被删除或移走。
        case flags([UInt32: Bool], checked: [UInt32])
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

    static func connect(_ account: MailAccount, password: String) async throws -> IMAPConnection {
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
        /// 报给界面的邮件 UID（最近 40 封），定期核对它们的已读标记、是否还在。
        var known: [UInt32] = []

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
                if box.uidValidity == nil || box.uidValidity != lastValidity {
                    lastUID = nil
                    known.removeAll()
                }
                lastValidity = box.uidValidity
                let validity = box.uidValidity ?? 0

                if let last = lastUID {
                    lastUID = try await fetchNew(session, after: last, validity: validity, known: &known)
                } else {
                    lastUID = try await readRecent(session, box: box, validity: validity, known: &known)
                }
                report(.status(.ready))
                try await refreshFlags(session, known: &known)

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
                    lastUID = try await fetchNew(session, after: lastUID ?? 0, validity: validity, known: &known)
                    // 在别的客户端读过、删掉的邮件，这里也跟着更新。
                    try await refreshFlags(session, known: &known)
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
    private func refreshFlags(_ session: IMAPConnection, known: inout [UInt32]) async throws {
        guard !known.isEmpty else { return }
        let checked = known
        let flags = try await session.uidFetchFlags(checked)
        known = checked.filter { flags[$0] != nil }
        report(.flags(flags, checked: checked))
    }

    private static func remember(_ uid: UInt32, in known: inout [UInt32]) {
        if !known.contains(uid) { known.append(uid) }
        if known.count > 40 { known.removeFirst(known.count - 40) }
    }

    private func readRecent(_ session: IMAPConnection, box: IMAPConnection.Mailbox, validity: UInt32, known: inout [UInt32]) async throws -> UInt32 {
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
            if let item = try await read(session, uid: uid, validity: validity, isNew: false) {
                report(.mail(item, isNew: false))
                Self.remember(uid, in: &known)
            }
        }
        return maxUID
    }

    private func fetchNew(_ session: IMAPConnection, after last: UInt32, validity: UInt32, known: inout [UInt32]) async throws -> UInt32 {
        // 「last+1:*」在没有新邮件时也会返回最后一封，要再过滤一次。
        let uids = try await session.uidSearch("UID \(last &+ 1):*").filter { $0 > last }
        var newest = last
        for uid in uids.prefix(Self.batch) {
            if let item = try await read(session, uid: uid, validity: validity, isNew: true) {
                report(.mail(item, isNew: true))
                Self.remember(uid, in: &known)
            }
            newest = max(newest, uid)
        }
        if uids.count > Self.batch, let maxUID = uids.last {
            newest = max(newest, maxUID)
        }
        return newest
    }

    private func read(_ session: IMAPConnection, uid: UInt32, validity: UInt32, isNew: Bool) async throws -> MailItem? {
        guard let message = try await session.fetch(uid: uid) else { return nil }
        return Self.makeItem(account: account, message: message, validity: validity, inTrash: false, arrivedNew: isNew)
    }

    static func makeItem(account: MailAccount, message: IMAPConnection.Message, validity: UInt32, inTrash: Bool, arrivedNew: Bool) -> MailItem {
        let parsed = MIME.parse(message.raw)
        let subject = parsed.subject.isEmpty ? "（无主题）" : parsed.subject
        let body = String(parsed.body.prefix(20000))
        let code = parsed.code
        var item = MailItem(
            accountID: account.id,
            accountEmail: account.email,
            uid: message.uid,
            from: parsed.from.isEmpty ? account.email : parsed.from,
            subject: subject,
            date: message.date ?? Date(),
            code: code,
            summary: parsed.summary,
            body: body,
            serverSeen: message.seen
        )
        item.validity = validity
        item.hasReceivedDate = message.date != nil
        item.inTrash = inTrash
        item.arrivedNew = arrivedNew
        item.codeLifetime = code.flatMap { MailPrivacy.explicitLifetime(subject: subject, body: body, code: $0) }
        item.meeting = MailCalendar.meeting(parsed.calendar)
        return item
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
