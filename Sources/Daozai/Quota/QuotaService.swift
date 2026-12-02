import Combine
import Foundation

/// 按账号分发到各个额度来源。
enum QuotaFetcher {
    static func fetch(_ account: QuotaAccount, previous: QuotaSnapshot?) async throws -> QuotaResult {
        let result: QuotaResult
        switch account.provider {
        case .codex: result = try await CodexQuota.fetch(account)
        case .kimi: result = try await KimiQuota.fetch(account)
        case .kiro: result = try await KiroQuota.fetch(account)
        case .claude: result = try await ClaudeQuota.fetch(account, previous: previous)
        case .antigravity: result = try await AntigravityQuota.fetch(account)
        case .gemini: result = try await GeminiQuota.fetch(account)
        case .doubao: result = try await DoubaoQuota.fetch(account)
        case .grokBot: result = try await GrokQuota.fetch(account)
        case .workBuddy: result = try await WorkBuddyQuota.fetch(account)
        case .deepSeek:
            let key = try QuotaVault.require(account)
            result = QuotaResult(snapshot: try await DeepSeekQuota.query(key: key), owner: nil)
        case .glm, .miniMax, .openCodeGo:
            let key = try QuotaVault.require(account)
            result = QuotaResult(snapshot: try await PlanQuota.query(PlanQuota.plan(account.provider, region: account.source), key: key), owner: nil)
        case .zcode:
            throw QuotaFailure(QuotaProvider.zcode.hint, retry: 0)
        case .newApi, .oneApi, .sub2Api, .relayGeneral, .relayCustom:
            let kind = RelayQuota.Kind(rawValue: account.kind ?? "") ?? fallbackKind(account.provider)
            let base = try QuotaInput.site(account.source, allowLoopbackHTTP: kind == .custom)
            result = QuotaResult(snapshot: try await RelayQuota.query(kind, base: base, secret: try QuotaVault.require(account)), owner: nil)
        }
        // 登录文件被换成了另一个账号：不把新账号的额度显示在旧账号名下。
        if let expected = account.owner, let actual = result.owner, expected != actual {
            throw QuotaFailure("\(account.provider.name) 已切换到另一个账号，请删除后重新连接", retry: 0)
        }
        return result
    }

    static func fallbackKind(_ provider: QuotaProvider) -> RelayQuota.Kind {
        switch provider {
        case .oneApi: return .oneApi
        case .sub2Api: return .sub2Api
        case .relayGeneral: return .general
        case .relayCustom: return .custom
        default: return .newApi
        }
    }
}

/// 一次失败的退避状态。凭据问题必须由用户恢复，重启岛仔也不会自动再试。
struct QuotaRetry: Codable {
    let message: String
    let attempts: Int
    let automaticAt: Date?
    let manualAt: Date

    init(_ failure: QuotaFailure, after previous: QuotaRetry?, now: Date) {
        message = failure.message
        attempts = min((previous?.attempts ?? 0) + 1, 4)
        let delays = [600, 1200, 2400, 3600]
        let delay = max(failure.retryAfter, delays[attempts - 1])
        automaticAt = failure.retryAfter == 0 ? nil : now.addingTimeInterval(TimeInterval(delay))
        manualAt = now.addingTimeInterval(TimeInterval(failure.rateLimited ? delay : 30))
    }

    func permitsRefresh(manual: Bool, now: Date) -> Bool {
        if manual { return manualAt <= now }
        return automaticAt.map { $0 <= now } ?? false
    }

    var detail: String {
        message + (automaticAt == nil ? " · 已暂停自动刷新" : " · 已延后自动重试")
    }
}

/// AI 额度：账号列表、定时刷新、本机登录扫描、连接新账号。
@MainActor
final class QuotaService: ObservableObject {
    static let interval: TimeInterval = 300

    @Published private(set) var accounts: [QuotaAccount] = []
    @Published private(set) var snapshots: [String: QuotaSnapshot] = [:]
    @Published private(set) var errors: [String: String] = [:]
    @Published private(set) var refreshing: Set<String> = []
    /// 展开页里正在查看附加明细的账号 ID（非持久化）。
    @Published var expandedID: String?

    /// 某个账号的额度从 10% 以上掉到 10% 以下。
    var onLow: ((QuotaAccount, QuotaSnapshot) -> Void)?

    /// 额度低于 10% 时在刘海处提醒。
    @Published var lowAlert: Bool = true {
        didSet { defaults.set(lowAlert, forKey: "quotaLowAlert") }
    }

    private var nextRefresh: [String: Date] = [:]
    private var retries: [String: QuotaRetry] = [:]
    private var requests: [String: UUID] = [:]
    private var networkConnected: Bool?
    private var timer: Timer?
    private let defaults: UserDefaults
    private let persistCache: Bool

    init(defaults: UserDefaults = .standard, persistCache: Bool = true) {
        self.defaults = defaults
        self.persistCache = persistCache
        self.lowAlert = defaults.object(forKey: "quotaLowAlert") as? Bool ?? true
    }

    private static var cacheURL: URL? {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?
            .appendingPathComponent("io.github.daozai.mac", isDirectory: true).appendingPathComponent("quota-cache.json")
    }

    /// 展开「额度」页的账号列表：严格按用户在设置中调整的展示顺序呈现（所见即所得）。
    var visibleAccounts: [QuotaAccount] {
        accounts.filter { $0.enabled }
    }

    /// 供收起态常驻显示：优先已标记常驻（图钉）且有快照的账号（按展示顺序），否则取第一个已启用且有快照的账号。
    var pinnedDisplay: (account: QuotaAccount, snapshot: QuotaSnapshot)? {
        let enabled = visibleAccounts
        for account in enabled where account.pinned {
            if let snapshot = snapshots[account.id], !snapshot.isEmpty {
                return (account, snapshot)
            }
        }
        for account in enabled {
            if let snapshot = snapshots[account.id], !snapshot.isEmpty {
                return (account, snapshot)
            }
        }
        return nil
    }

    func start() {
        if let data = defaults.data(forKey: "quotaAccounts"), let saved = try? JSONDecoder().decode([QuotaAccount].self, from: data) {
            accounts = saved
        }
        if persistCache, let url = Self.cacheURL, let data = try? Data(contentsOf: url), let cached = try? JSONDecoder().decode([String: QuotaSnapshot].self, from: data) {
            snapshots = cached.filter { key, _ in accounts.contains { $0.id == key } }
        }
        if let data = defaults.data(forKey: "quotaRetries"),
           let saved = try? JSONDecoder().decode([String: QuotaRetry].self, from: data) {
            retries = saved.filter { id, _ in accounts.contains { $0.id == id } }
            errors = retries.mapValues(\.detail)
        }
        // 第一次运行：自动扫描本机已登录的工具，省去手动添加。
        if defaults.object(forKey: "quotaDiscovered") == nil {
            defaults.set(true, forKey: "quotaDiscovered")
            _ = discoverLocal()
        }
        let timer = Timer(timeInterval: 60, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.refreshDue() }
        }
        timer.tolerance = 10
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
        refreshDue()
    }

    func stop() {
        timer?.invalidate()
        timer = nil
        requests.removeAll()
        refreshing.removeAll()
        networkConnected = nil
    }

    // MARK: - 刷新

    func updateConnectivity(_ connected: Bool) {
        guard networkConnected != connected else { return }
        networkConnected = connected
        if connected {
            for account in accounts where account.enabled && errors[account.id] == Self.offlineMessage {
                errors[account.id] = retries[account.id]?.detail
            }
            refreshDue()
        } else {
            for account in accounts where account.enabled && Self.requiresNetwork(account) {
                if let retry = retries[account.id], retry.automaticAt == nil { continue }
                errors[account.id] = Self.offlineMessage
            }
        }
    }

    private static let offlineMessage = "网络已断开 · 恢复连接后再更新"

    private static func requiresNetwork(_ account: QuotaAccount) -> Bool {
        if account.provider == .claude || account.provider == .zcode { return false }
        if account.provider == .relayCustom, let host = URLComponents(string: account.source)?.host?.lowercased() {
            return !["localhost", "127.0.0.1", "::1", "[::1]"].contains(host)
        }
        return true
    }

    func refreshDue() {
        for account in accounts where account.enabled { refresh(account.id, manual: false) }
    }

    func refreshAll() {
        for account in accounts where account.enabled { refresh(account.id) }
    }

    func refresh(_ id: String, manual: Bool = true) {
        guard let account = accounts.first(where: { $0.id == id }), account.enabled, requests[id] == nil else { return }
        let now = Date()
        if let retry = retries[id], !retry.permitsRefresh(manual: manual, now: now) { return }
        if !manual, (nextRefresh[id] ?? .distantPast) > now { return }
        if Self.requiresNetwork(account), networkConnected != true {
            if networkConnected == false { errors[id] = Self.offlineMessage }
            return
        }
        let request = UUID()
        requests[id] = request
        refreshing.insert(id)
        let previous = snapshots[id]
        Task {
            do {
                let result = try await QuotaFetcher.fetch(account, previous: previous)
                guard finishRequest(id, request) else { return }
                finish(id, result: result)
            } catch {
                guard finishRequest(id, request), !(error is CancellationError) else { return }
                finish(id, failure: error as? QuotaFailure ?? QuotaFailure("额度查询失败，请检查连接后重试"))
            }
        }
    }

    // 已发出的查询结束前仍占用该账号，快速关闭再开启也不会并发查询。
    private func finishRequest(_ id: String, _ request: UUID) -> Bool {
        guard requests[id] == request else { return false }
        requests[id] = nil
        refreshing.remove(id)
        return accounts.contains { $0.id == id && $0.enabled }
    }

    private func finish(_ id: String, result: QuotaResult) {
        guard let index = accounts.firstIndex(where: { $0.id == id }) else { return }
        let before = snapshots[id]?.lowest
        snapshots[id] = result.snapshot
        if retries.removeValue(forKey: id) != nil { saveRetries() }
        errors[id] = Self.requiresNetwork(accounts[index]) && networkConnected == false ? Self.offlineMessage : nil
        nextRefresh[id] = Date().addingTimeInterval(Self.interval)
        if accounts[index].owner == nil, let owner = result.owner {
            accounts[index].owner = owner
            save()
        }
        if lowAlert, let before, before >= 10, let after = result.snapshot.lowest, after < 10 {
            onLow?(accounts[index], result.snapshot)
        }
        saveCache()
    }

    private func finish(_ id: String, failure: QuotaFailure) {
        let retry = QuotaRetry(failure, after: retries[id], now: Date())
        retries[id] = retry
        errors[id] = retry.detail
        saveRetries()
    }

    private func saveRetries() {
        if let data = try? JSONEncoder().encode(retries) { defaults.set(data, forKey: "quotaRetries") }
    }

    // MARK: - 账号管理

    func add(_ account: QuotaAccount, secret: String?, result: QuotaResult?) throws {
        var account = account
        if let secret {
            let ref = account.credential ?? "quota-\(account.id)"
            try QuotaVault.save(secret, for: ref)
            account.credential = ref
        }
        if let owner = result?.owner { account.owner = owner }
        if accounts.isEmpty { account.pinned = true }
        accounts.append(account)
        if let snapshot = result?.snapshot {
            snapshots[account.id] = snapshot
            nextRefresh[account.id] = Date().addingTimeInterval(Self.interval)
        }
        save()
        saveCache()
        if result == nil { refresh(account.id, manual: false) }
    }

    func remove(_ account: QuotaAccount) {
        if let ref = account.credential { QuotaVault.delete(ref) }
        accounts.removeAll { $0.id == account.id }
        snapshots[account.id] = nil
        errors[account.id] = nil
        nextRefresh[account.id] = nil
        requests[account.id] = nil
        refreshing.remove(account.id)
        if retries.removeValue(forKey: account.id) != nil { saveRetries() }
        save()
        saveCache()
    }

    func setEnabled(_ enabled: Bool, for id: String) {
        guard let index = accounts.firstIndex(where: { $0.id == id }) else { return }
        guard accounts[index].enabled != enabled else { return }
        accounts[index].enabled = enabled
        save()
        if enabled {
            refresh(id)
        }
    }

    func setPinned(_ pinned: Bool, for id: String) {
        guard let index = accounts.firstIndex(where: { $0.id == id }) else { return }
        accounts[index].pinned = pinned
        save()
    }

    func setColor(_ color: QuotaColor?, for id: String) {
        guard let index = accounts.firstIndex(where: { $0.id == id }) else { return }
        accounts[index].customColor = color
        save()
    }

    func rename(_ id: String, to alias: String) {
        guard let index = accounts.firstIndex(where: { $0.id == id }) else { return }
        let trimmed = alias.trimmingCharacters(in: .whitespacesAndNewlines)
        accounts[index].alias = trimmed.isEmpty ? accounts[index].provider.name : trimmed
        save()
    }

    /// 调整账号展示顺序（上移 offset = -1，下移 offset = 1），立即持久化并同步到岛上「额度」页。
    func move(_ id: String, offset: Int) {
        guard let from = accounts.firstIndex(where: { $0.id == id }) else { return }
        let to = from + offset
        guard accounts.indices.contains(to) else { return }
        accounts.swapAt(from, to)
        save()
    }

    /// 已经添加过这个登录文件 / CLI / 站点 + 协议。
    func contains(provider: QuotaProvider, source: String) -> Bool {
        accounts.contains { $0.provider == provider && $0.source == source && !source.isEmpty }
    }

    /// 扫描本机已登录的工具：Codex、Kimi、Kiro、Claude Code（已有采集记录时）、Claude 桌面版、Antigravity CLI。返回新增数量。
    @discardableResult
    func discoverLocal() -> Int {
        let fm = FileManager.default
        var found: [(QuotaProvider, String, String)] = []
        func expand(_ p: String) -> String { (p as NSString).expandingTildeInPath }
        for (provider, paths) in [(QuotaProvider.codex, CodexQuota.candidatePaths), (.kimi, KimiQuota.candidatePaths), (.kiro, KiroQuota.candidatePaths)] {
            for path in paths.map(expand) where fm.fileExists(atPath: path) {
                found.append((provider, path, "\(provider.name) · 本机"))
                break
            }
        }
        if fm.fileExists(atPath: ClaudeQuota.codeUsagePath) { found.append((.claude, ClaudeQuota.codeUsagePath, "Claude Code")) }
        if fm.fileExists(atPath: ClaudeQuota.desktopDirectory + "/plan-usage-history.json") {
            found.append((.claude, ClaudeQuota.desktopConfigPath, "Claude 桌面版"))
        }
        if let cli = AntigravityQuota.discover() { found.append((.antigravity, cli, "Antigravity")) }

        var added = 0
        for (provider, source, alias) in found where !contains(provider: provider, source: source) {
            let account = QuotaAccount(id: QuotaAccount.newID(provider), provider: provider, alias: alias, source: source)
            try? add(account, secret: nil, result: nil)
            added += 1
        }
        return added
    }

    private func save() {
        if let data = try? JSONEncoder().encode(accounts) { defaults.set(data, forKey: "quotaAccounts") }
    }

    private func saveCache() {
        guard persistCache, let url = Self.cacheURL else { return }
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        if let data = try? JSONEncoder().encode(snapshots) { try? data.write(to: url, options: .atomic) }
    }
}

/// 设置里「添加额度账号」的表单。界面状态都在这里（不用 @State）。
@MainActor
final class QuotaAddForm: ObservableObject {
    /// 表单里的「来源」：19 个来源里可以单独添加的，加上合并的「中转站」。
    enum Choice: Hashable, Identifiable {
        case provider(QuotaProvider)
        case relay

        var id: String {
            switch self {
            case .provider(let p): return p.rawValue
            case .relay: return "relay"
            }
        }

        var title: String {
            switch self {
            case .provider(let p): return p == .newApi ? "中转站" : p.name
            case .relay: return "中转站"
            }
        }
    }

    static let choices: [Choice] = [
        .provider(.codex), .provider(.claude), .provider(.kimi), .provider(.kiro), .provider(.gemini), .provider(.antigravity),
        .provider(.grokBot), .provider(.workBuddy), .provider(.doubao), .provider(.deepSeek), .provider(.glm), .provider(.miniMax),
        .provider(.openCodeGo), .relay,
    ]

    @Published var isPresented = false
    @Published var choice: Choice = .provider(.codex) { didSet { prefill() } }
    @Published var alias = ""
    @Published var path = ""
    @Published var key = ""
    @Published var region = "cn"
    @Published var baseURL = ""
    @Published var relayKind: RelayQuota.Kind = .auto
    @Published var userToken = ""
    @Published var userID = ""
    @Published var script = RelayScript.defaultScript
    @Published var email = ""
    @Published var cookie = ""
    @Published var claudeDesktop = false
    @Published private(set) var busy = false
    @Published private(set) var status: String?
    @Published private(set) var error: String?

    private weak var service: QuotaService?
    private var task: Task<Void, Never>?

    init(service: QuotaService) {
        self.service = service
    }

    var provider: QuotaProvider {
        switch choice {
        case .provider(let p): return p
        case .relay: return relayKind.provider
        }
    }

    var hint: String {
        if case .relay = choice { return QuotaProvider.newApi.hint }
        return provider.hint
    }

    var claudeCollector: ClaudeQuota.CollectorState { ClaudeQuota.collectorState() }

    func present() {
        isPresented = true
        error = nil
        status = nil
        prefill()
    }

    func cancel() {
        task?.cancel()
        task = nil
        busy = false
        isPresented = false
        clearSecrets()
    }

    private func clearSecrets() {
        key = ""; userToken = ""; cookie = ""; script = RelayScript.defaultScript
    }

    /// 选好来源后，把能自动找到的路径先填上。
    private func prefill() {
        error = nil
        status = nil
        func first(_ paths: [String]) -> String {
            paths.map { ($0 as NSString).expandingTildeInPath }.first { FileManager.default.fileExists(atPath: $0) }
                ?? (paths.first.map { ($0 as NSString).expandingTildeInPath } ?? "")
        }
        switch provider {
        case .codex: path = first(CodexQuota.candidatePaths)
        case .kimi: path = first(KimiQuota.candidatePaths)
        case .kiro: path = first(KiroQuota.candidatePaths)
        case .antigravity: path = AntigravityQuota.discover() ?? ""
        default: break
        }
    }

    func installClaudeCollector() {
        do {
            try ClaudeQuota.installCollector()
            status = "已配置 Claude Code 状态栏。在 Claude Code 里发一条消息后，这里就能读到额度。"
            error = nil
            objectWillChange.send()
        } catch let failure as QuotaFailure {
            error = failure.message
        } catch {
            self.error = error.localizedDescription
        }
    }

    func submit() {
        guard let service, !busy else { return }
        busy = true
        error = nil
        status = provider.connection == .browser ? "已打开浏览器，请在浏览器里完成登录…" : "正在连接…"
        let provider = self.provider
        let alias = self.alias.trimmingCharacters(in: .whitespacesAndNewlines)
        let snapshot = Snapshot(form: self)
        task = Task {
            do {
                let (account, secret, result) = try await Self.connect(provider, snapshot, alias: alias, service: service, cancelled: { Task.isCancelled })
                try service.add(account, secret: secret, result: result)
                busy = false
                status = nil
                isPresented = false
                clearSecrets()
            } catch let failure as QuotaFailure {
                busy = false
                status = nil
                error = failure.message
            } catch is CancellationError {
                busy = false
                status = nil
            } catch {
                busy = false
                status = nil
                self.error = error.localizedDescription
            }
        }
    }

    /// 表单内容的快照，交给后台连接用。
    struct Snapshot: Sendable {
        var path, key, region, baseURL, userToken, userID, script, email, cookie: String
        var relayKind: RelayQuota.Kind
        var claudeDesktop: Bool

        @MainActor
        init(form: QuotaAddForm) {
            path = form.path.trimmingCharacters(in: .whitespacesAndNewlines)
            key = form.key; region = form.region; baseURL = form.baseURL; userToken = form.userToken; userID = form.userID
            script = form.script; email = form.email; cookie = form.cookie; relayKind = form.relayKind; claudeDesktop = form.claudeDesktop
        }
    }

    /// 校验输入并试查一次；成功才保存。返回账号、要放进钥匙串的凭据、首次查询结果（Claude Code 还没有记录时为空）。
    static func connect(_ provider: QuotaProvider, _ f: Snapshot, alias: String, service: QuotaService,
                        cancelled: @escaping () -> Bool) async throws -> (QuotaAccount, String?, QuotaResult?) {
        var account = QuotaAccount(id: QuotaAccount.newID(provider), provider: provider, alias: alias.isEmpty ? provider.name : alias)
        switch provider {
        case .codex, .kimi, .kiro:
            let path = (f.path as NSString).expandingTildeInPath
            guard FileManager.default.fileExists(atPath: path) else { throw QuotaFailure("找不到登录文件，请先在 \(provider.name) 中登录", retry: 0) }
            guard !service.contains(provider: provider, source: path) else { throw QuotaFailure("这个登录文件已经添加过了", retry: 0) }
            account.source = path
            return (account, nil, try await QuotaFetcher.fetch(account, previous: nil))
        case .claude:
            if f.claudeDesktop {
                account.source = ClaudeQuota.desktopConfigPath
                if alias.isEmpty { account.alias = "Claude 桌面版" }
            } else {
                _ = try ClaudeQuota.codeIdentity(ClaudeQuota.codeDirectory)
                account.source = ClaudeQuota.codeUsagePath
                if alias.isEmpty { account.alias = "Claude Code" }
            }
            guard !service.contains(provider: .claude, source: account.source) else { throw QuotaFailure("已经添加过了", retry: 0) }
            // Claude Code 刚配置好采集、还没有记录时也允许添加：下次使用后自动出现。
            let result = try? await QuotaFetcher.fetch(account, previous: nil)
            if result == nil && f.claudeDesktop { _ = try await QuotaFetcher.fetch(account, previous: nil) }
            return (account, nil, result)
        case .antigravity:
            let path = (f.path.trimmingCharacters(in: .whitespacesAndNewlines) as NSString).expandingTildeInPath
            guard FileManager.default.isExecutableFile(atPath: path) else { throw QuotaFailure("找不到 Antigravity CLI（agy），请先安装或填写它的路径", retry: 0) }
            account.source = path
            return (account, nil, try await QuotaFetcher.fetch(account, previous: nil))
        case .deepSeek, .glm, .miniMax, .openCodeGo:
            let key = try QuotaInput.key(f.key)
            account.source = [.glm, .miniMax].contains(provider) ? f.region : ""
            let snapshot: QuotaSnapshot
            if provider == .deepSeek {
                snapshot = try await DeepSeekQuota.query(key: key)
            } else {
                snapshot = try await PlanQuota.query(PlanQuota.plan(provider, region: account.source), key: key)
            }
            if alias.isEmpty, [.glm, .miniMax].contains(provider) { account.alias = "\(provider.name) · \(f.region == "global" ? "国际区" : "中国区")" }
            return (account, key, QuotaResult(snapshot: snapshot, owner: Hash.sha256(key)))
        case .gemini:
            let mail = try GeminiQuota.email(f.email)
            let header = try GeminiQuota.cookie(f.cookie)
            let snapshot = try await GeminiQuota.query(email: mail, cookie: header)
            if alias.isEmpty { account.alias = "Gemini · \(mail)" }
            return (account, QJSON.string(fromJSON: ["email": mail, "cookie": header]), QuotaResult(snapshot: snapshot, owner: Hash.sha256(mail)))
        case .doubao:
            let header = try DoubaoQuota.cookie(f.cookie)
            let snapshot = try await DoubaoQuota.query(cookie: header)
            let owner = (QuotaInput.cookieValue(header, "uid_tt") ?? QuotaInput.cookieValue(header, "sessionid")).map(Hash.sha256)
            return (account, header, QuotaResult(snapshot: snapshot, owner: owner))
        case .grokBot:
            let (session, label) = try await GrokQuota.login(cancelled: cancelled)
            if alias.isEmpty { account.alias = label }
            let secret = GrokQuota.encode(session)
            // 先放进钥匙串再试查，试查用的就是保存后的凭据。
            account.credential = "quota-\(account.id)"
            try QuotaVault.save(secret, for: account.credential!)
            do {
                let result = try await QuotaFetcher.fetch(account, previous: nil)
                return (account, QuotaVault.load(account.credential!) ?? secret, result)
            } catch {
                QuotaVault.delete(account.credential!)
                throw error
            }
        case .workBuddy:
            let (auth, snapshot) = try await WorkBuddyQuota.login(cancelled: cancelled)
            return (account, WorkBuddyQuota.encode(auth), QuotaResult(snapshot: snapshot, owner: Hash.sha256(auth.uid)))
        case .newApi, .oneApi, .sub2Api, .relayGeneral, .relayCustom:
            let kind = f.relayKind
            let base = try QuotaInput.site(f.baseURL, allowLoopbackHTTP: kind == .custom)
            account.source = base
            let secret: String
            switch kind {
            case .newApiUser:
                _ = try QuotaInput.key(f.userToken, name: "用户 Access Token")
                secret = QJSON.string(fromJSON: ["access_token": f.userToken.trimmingCharacters(in: .whitespacesAndNewlines), "user_id": f.userID.trimmingCharacters(in: .whitespaces)])
            case .custom:
                secret = QJSON.string(fromJSON: ["script": f.script, "api_key": f.key.trimmingCharacters(in: .whitespacesAndNewlines),
                                                 "access_token": f.userToken.trimmingCharacters(in: .whitespacesAndNewlines), "user_id": f.userID.trimmingCharacters(in: .whitespaces)])
            default:
                secret = try QuotaInput.key(f.key)
            }
            var finalKind = kind
            let snapshot: QuotaSnapshot
            if kind == .auto {
                let detected = try await RelayQuota.detect(base: base, key: secret)
                finalKind = detected.0
                snapshot = detected.1
            } else {
                snapshot = try await RelayQuota.query(kind, base: base, secret: secret)
            }
            account.provider = finalKind.provider
            account.kind = finalKind.rawValue
            if alias.isEmpty { account.alias = URL(string: base)?.host ?? finalKind.provider.name }
            return (account, secret, QuotaResult(snapshot: snapshot, owner: nil))
        case .zcode:
            throw QuotaFailure(QuotaProvider.zcode.hint, retry: 0)
        }
    }
}
