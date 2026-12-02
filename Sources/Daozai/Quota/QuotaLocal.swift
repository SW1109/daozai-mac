import Foundation

/// 一次查询的结果：额度快照，以及服务端返回的账号标识（用于发现登录换了账号）。
struct QuotaResult {
    var snapshot: QuotaSnapshot
    var owner: String?
}

private func expand(_ path: String) -> String { (path as NSString).expandingTildeInPath }
private func modified(_ path: String) -> Date? {
    (try? FileManager.default.attributesOfItem(atPath: expand(path)))?[.modificationDate] as? Date
}

// MARK: - Codex

/// Codex：只读 ~/.codex/auth.json，查询 ChatGPT 订阅的 5 小时 / 每周额度（对应上游 quota.rs 的 Codex 分支）。
enum CodexQuota {
    static var candidatePaths: [String] {
        var paths = ["~/.codex/auth.json"]
        if let home = ProcessInfo.processInfo.environment["CODEX_HOME"], !home.isEmpty { paths.append(home + "/auth.json") }
        return paths
    }

    struct Login { var token: String; var accountID: String?; var identity: String? }

    static func login(_ path: String) throws -> Login {
        guard let root = QJSON.read(path) as? [String: Any] else { throw QuotaFailure("无法读取 Codex 登录文件，请先在 Codex 中登录", retry: 0) }
        let v = (root["auth_json"] as? [String: Any]) ?? root
        guard let token = QJSON.string(QJSON.path(v, "tokens", "access_token")) ?? QJSON.string(v["access_token"]) else {
            throw QuotaFailure("未找到 Codex 订阅账号的登录凭据，请在 Codex 中用 ChatGPT 账号登录", retry: 0)
        }
        let claims = QJSON.jwtClaims(token) ?? [:]
        let auth = claims["https://api.openai.com/auth"] as? [String: Any]
        let accountID = QJSON.string(QJSON.path(v, "tokens", "account_id")) ?? QJSON.string(v["account_id"]) ?? QJSON.string(auth?["chatgpt_account_id"])
        let user = QJSON.string(auth?["chatgpt_user_id"]) ?? QJSON.string(claims["sub"])
        let identity = accountID.flatMap { a in user.map { "\(a):\($0)" } }
        return Login(token: token, accountID: accountID, identity: identity)
    }

    static func fetch(_ account: QuotaAccount) async throws -> QuotaResult {
        let auth = try login(account.source)
        let stamp = modified(account.source)
        var headers = ["Authorization": "Bearer \(auth.token)", "User-Agent": "codex-cli/Daozai"]
        if let id = auth.accountID { headers["ChatGPT-Account-Id"] = id }
        let response = try await QuotaHTTP.send("GET", "https://chatgpt.com/backend-api/wham/usage", headers: headers, service: "Codex 额度服务")
        guard response.ok else {
            throw QuotaHTTP.failure(response, service: "Codex", unauthorized: "Codex 登录已失效或权限不足，请在 Codex 中重新登录")
        }
        if modified(account.source) != stamp { throw QuotaFailure("Codex 登录信息已变化，稍后自动刷新", retry: 5) }
        guard let json = response.json else { throw QuotaFailure("Codex 没有返回有效的额度数据") }
        return QuotaResult(snapshot: try parse(json), owner: auth.identity.map(Hash.sha256))
    }

    static func window(_ value: Any?) -> QuotaWindow? {
        guard let v = value as? [String: Any], let used = QJSON.number(v["used_percent"]) else { return nil }
        let seconds = QJSON.int(v["limit_window_seconds"]).flatMap { $0 > 0 ? $0 : nil }
        return QuotaWindow(label: QuotaFormat.cadence(seconds), seconds: seconds, remaining: min(max(100 - used, 0), 100), reset: QJSON.date(v["reset_at"]))
    }

    static func parse(_ json: Any) throws -> QuotaSnapshot {
        guard let v = json as? [String: Any], let rate = v["rate_limit"] as? [String: Any] else {
            throw QuotaFailure("Codex 没有返回额度信息")
        }
        var snapshot = QuotaSnapshot(plan: QJSON.string(v["plan_type"]) ?? "")
        for key in ["primary_window", "secondary_window"] where !(rate[key] is NSNull) && rate[key] != nil {
            guard let w = window(rate[key]) else { throw QuotaFailure("Codex 额度字段不完整，暂时无法判断周期") }
            snapshot.windows.append(w)
        }
        for extra in QJSON.array(v["additional_rate_limits"]) ?? [] {
            let name = QJSON.string(QJSON.path(extra, "limit_name")) ?? QJSON.string(QJSON.path(extra, "limit_id")) ?? "额外额度"
            for key in ["primary_window", "secondary_window"] {
                if var w = window(QJSON.path(extra, "rate_limit", key)) {
                    w.label = "\(name) · \(w.label)"
                    snapshot.extra.append(w)
                }
            }
        }
        guard !snapshot.windows.isEmpty else { throw QuotaFailure("Codex 未提供周期额度，暂不绘制进度") }
        snapshot.windows.sort { ($0.seconds ?? Int.max) < ($1.seconds ?? Int.max) }
        return snapshot
    }
}

// MARK: - Kimi

enum KimiQuota {
    static let relogin = "Kimi 登录已失效，请在 Kimi Code 重新登录"
    static let candidatePaths = ["~/.kimi/credentials/kimi-code.json", "~/.kimi-code/credentials/kimi-code.json"]

    static func fetch(_ account: QuotaAccount) async throws -> QuotaResult {
        guard let v = QJSON.read(account.source) as? [String: Any], let token = QJSON.string(v["access_token"]) else {
            throw QuotaFailure("未找到 Kimi Code 的登录凭据，请先在 Kimi Code 中登录", retry: 0)
        }
        let claims = QJSON.jwtClaims(token) ?? [:]
        let expires = QJSON.number(v["expires_at"]).flatMap { $0 != 0 ? $0 : nil } ?? QJSON.number(claims["exp"])
        // 过期时不发请求：Kimi Code 续期后会改写登录文件，下次定时刷新会读到新登录。
        if let expires, expires <= Date().timeIntervalSince1970 { throw QuotaFailure(relogin, retry: 120) }
        let stamp = modified(account.source)
        let response = try await QuotaHTTP.send("GET", "https://api.kimi.com/coding/v1/usages",
                                                headers: ["Authorization": "Bearer \(token)"], service: "Kimi 额度服务")
        switch response.status {
        case 200..<300: break
        case 401: throw QuotaFailure(relogin, retry: 0)
        case 403: throw QuotaFailure("当前账号没有查询 Kimi Code 订阅额度的权限", retry: 0)
        default: throw QuotaHTTP.failure(response, service: "Kimi")
        }
        if modified(account.source) != stamp { throw QuotaFailure("Kimi 登录信息已变化，稍后自动刷新", retry: 5) }
        guard let json = response.json else { throw QuotaFailure("Kimi 没有返回有效的额度数据") }
        let owner = QJSON.string(claims["user_id"]) ?? QJSON.string(claims["sub"])
        return QuotaResult(snapshot: try parse(json), owner: owner.map(Hash.sha256))
    }

    static func parse(_ json: Any) throws -> QuotaSnapshot {
        guard let v = json as? [String: Any] else { throw QuotaFailure("Kimi 没有返回有效的额度数据") }
        var snapshot = QuotaSnapshot()
        if let usages = v["usages"] as? [String: Any] {
            let keys: [(String, String, Int?)] = [("limit_5h", "5 小时", 18000), ("limit_7d", "本周", 604_800),
                                                  ("limit_month_total", "本月总额度", nil), ("limit_month_code", "本月编程", nil)]
            for (key, label, seconds) in keys {
                guard let entry = usages[key] as? [String: Any], let used = QJSON.number(entry["used_ratio"]), (0...1).contains(used) else { continue }
                snapshot.windows.append(QuotaWindow(label: label, seconds: seconds, remaining: (1 - used) * 100, reset: QJSON.date(entry["reset_time"])))
            }
            if !snapshot.windows.isEmpty { return snapshot }
        }
        if v.isEmpty { throw QuotaFailure("Kimi 已登录，官网暂未返回周期额度") }
        func section(_ value: Any?, _ seconds: Int?) -> QuotaWindow? {
            guard let s = value as? [String: Any], let limit = QJSON.number(s["limit"]), limit > 0 else { return nil }
            guard let remaining = QJSON.number(s["remaining"]) ?? QJSON.number(s["used"]).map({ limit - $0 }) else { return nil }
            return QuotaWindow(label: QuotaFormat.cadence(seconds), seconds: seconds, remaining: min(max(remaining / limit * 100, 0), 100), reset: QJSON.date(s["resetTime"]))
        }
        if let w = section(v["usage"], 604_800) { snapshot.windows.append(w) }
        for limit in QJSON.array(v["limits"]) ?? [] {
            let duration = QJSON.int(QJSON.path(limit, "window", "duration"))
            let factor: Int?
            switch QJSON.string(QJSON.path(limit, "window", "timeUnit")) {
            case "TIME_UNIT_MINUTE": factor = 60
            case "TIME_UNIT_HOUR": factor = 3600
            case "TIME_UNIT_DAY": factor = 86400
            case "TIME_UNIT_SECOND": factor = 1
            default: factor = nil
            }
            let seconds = duration.flatMap { d in factor.map { d * $0 } }
            if let w = section(QJSON.path(limit, "detail"), seconds), !snapshot.windows.contains(where: { $0.seconds == w.seconds }) {
                snapshot.windows.append(w)
            }
        }
        guard !snapshot.windows.isEmpty else { throw QuotaFailure("Kimi 未提供周期额度，暂不绘制进度") }
        snapshot.windows.sort { ($0.seconds ?? Int.max) < ($1.seconds ?? Int.max) }
        return snapshot
    }
}

// MARK: - Kiro

/// Kiro：只读登录缓存并调用 GetUsageLimits，不回写、不续期（对应上游 kiro_quota.rs）。
enum KiroQuota {
    static let candidatePaths = ["~/.aws/sso/cache/kiro-auth-token.json"]

    struct Login { var token: String; var profileARN: String?; var region: String }

    static func endpoint(_ region: String) throws -> String {
        switch region {
        case "us-east-1": return "https://codewhisperer.us-east-1.amazonaws.com/"
        case "eu-central-1": return "https://q.eu-central-1.amazonaws.com/"
        default: throw QuotaFailure("暂不支持此 Kiro 区域，请使用美国东部或欧洲中部区域的登录", retry: 0)
        }
    }

    static func login(_ root: [String: Any]) throws -> Login {
        for field in ["profileArn", "region"] where root[field] != nil && !(root[field] is NSNull) && !(root[field] is String) {
            throw QuotaFailure("Kiro 登录区域或 profileArn 字段无效", retry: 0)
        }
        guard let token = root["accessToken"] as? String, !token.isEmpty, token.count <= 65536,
              token.unicodeScalars.allSatisfy({ $0.isASCII && $0.value > 32 && $0.value != 127 }) else {
            throw QuotaFailure("未找到有效的 Kiro 登录凭据，请先在 Kiro 中登录", retry: 0)
        }
        let arn = QJSON.string(root["profileArn"])
        var arnRegion: String?
        if let arn {
            let parts = arn.split(separator: ":", maxSplits: 5, omittingEmptySubsequences: false).map(String.init)
            guard parts.count == 6, parts[0] == "arn", parts[1] == "aws", ["codewhisperer", "qdeveloper"].contains(parts[2]), !parts[3].isEmpty else {
                throw QuotaFailure("Kiro 登录中的 profileArn 无效", retry: 0)
            }
            arnRegion = parts[3]
        }
        let explicit = QJSON.string(root["region"])
        if let explicit, let arnRegion, explicit != arnRegion { throw QuotaFailure("Kiro 登录区域与 profileArn 不一致，请在 Kiro 中重新登录", retry: 0) }
        let region = arnRegion ?? explicit ?? "us-east-1"
        _ = try endpoint(region)
        return Login(token: token, profileARN: arn, region: region)
    }

    static func fetch(_ account: QuotaAccount) async throws -> QuotaResult {
        guard let root = QJSON.read(account.source) as? [String: Any] else { throw QuotaFailure("无法读取 Kiro 登录文件，请先在 Kiro 中登录", retry: 0) }
        let l = try login(root)
        let body: [String: Any] = l.profileARN.map { ["profileArn": $0] } ?? [:]
        let response = try await QuotaHTTP.json("POST", try endpoint(l.region), headers: [
            "Content-Type": "application/x-amz-json-1.0",
            "X-Amz-Target": "AmazonCodeWhispererService.GetUsageLimits",
            "Authorization": "Bearer \(l.token)",
        ], body: body, service: "Kiro 额度服务")
        switch response.status {
        case 200..<300: break
        case 401, 403: throw QuotaFailure("Kiro 登录已过期，请打开 Kiro 重新登录后刷新额度", retry: 0)
        default: throw QuotaHTTP.failure(response, service: "Kiro")
        }
        // 请求期间 Kiro 续期改写了缓存：这次结果不一定属于新登录，稍后重查。
        if let current = QJSON.read(account.source) as? [String: Any], let now = try? login(current),
           now.token != l.token || now.profileARN != l.profileARN || now.region != l.region {
            throw QuotaFailure("Kiro 登录信息已变化，稍后自动刷新", retry: 5)
        }
        guard let json = response.json as? [String: Any] else { throw QuotaFailure("Kiro 额度响应无效") }
        return try parse(json)
    }

    private static func amount(_ v: [String: Any], _ precise: String, _ integer: String) throws -> Double {
        let raw = (v[precise] == nil || v[precise] is NSNull) ? v[integer] : v[precise]
        guard let n = QJSON.number(raw), n >= 0 else { throw QuotaFailure("Kiro 额度字段无效，暂时无法显示") }
        return n
    }

    private struct Pool { var label: String; var amount: QuotaAmount; var reset: Date? }

    private static func activePool(_ value: Any?, status: String, expiry: String, label: String) throws -> Pool? {
        guard let v = value as? [String: Any] else { return nil }
        guard let state = v[status] as? String else { throw QuotaFailure("Kiro 积分池状态缺失，暂时无法显示完整点数") }
        if ["EXPIRED", "INACTIVE"].contains(state.uppercased()) { return nil }
        guard state.uppercased() == "ACTIVE" else { throw QuotaFailure("Kiro 积分池状态未知，暂时无法显示完整点数") }
        if v[expiry] != nil && !(v[expiry] is NSNull) {
            guard let expires = QJSON.date(v[expiry]) else { throw QuotaFailure("Kiro 额度到期时间无效") }
            if expires <= Date() { return nil }
        }
        let limit = try amount(v, "usageLimitWithPrecision", "usageLimit")
        let used = try amount(v, "currentUsageWithPrecision", "currentUsage")
        return Pool(label: label, amount: QuotaAmount(remaining: max(limit - used, 0), limit: limit), reset: nil)
    }

    static func parse(_ v: [String: Any]) throws -> QuotaResult {
        guard let user = QJSON.string(QJSON.path(v, "userInfo", "userId")), user.count <= 4096 else {
            throw QuotaFailure("Kiro 未返回可核验的用户标识，暂不显示此账号额度")
        }
        let owner = "kiro-user:" + Hash.sha256(user)
        var snapshot = QuotaSnapshot(plan: QJSON.string(QJSON.path(v, "subscriptionInfo", "subscriptionTitle")) ?? "Kiro")
        guard let rows = v["usageBreakdownList"] as? [[String: Any]] else { throw QuotaFailure("Kiro 未返回用量明细") }
        guard let credit = rows.first(where: { ($0["resourceType"] as? String) == "CREDIT" }) else { throw QuotaFailure("Kiro 未返回套餐额度") }
        let limit = try amount(credit, "usageLimitWithPrecision", "usageLimit")
        let used = try amount(credit, "currentUsageWithPrecision", "currentUsage")
        let hasOverage = !((credit["currentOveragesWithPrecision"] == nil || credit["currentOveragesWithPrecision"] is NSNull)
                           && (credit["currentOverages"] == nil || credit["currentOverages"] is NSNull))
        var overage = 0.0
        if hasOverage { overage = try amount(credit, "currentOveragesWithPrecision", "currentOverages") }
        let reset = QJSON.date(credit["nextDateReset"]) ?? QJSON.date(v["nextDateReset"])
        var pools = [Pool(label: "月度额度", amount: QuotaAmount(remaining: max(limit - max(used - overage, 0), 0), limit: limit), reset: reset)]
        if let trial = try activePool(credit["freeTrialInfo"], status: "freeTrialStatus", expiry: "freeTrialExpiry", label: "试用额度") { pools.append(trial) }
        let bonuses: [Any]
        switch credit["bonuses"] {
        case nil, is NSNull: bonuses = []
        case let list as [Any]: bonuses = list
        case let one as [String: Any]: bonuses = [one]
        default: throw QuotaFailure("Kiro 赠送额度格式异常，暂时无法显示完整点数")
        }
        for bonus in bonuses {
            guard let b = bonus as? [String: Any] else { throw QuotaFailure("Kiro 赠送额度明细无效，暂时无法显示完整点数") }
            if let pool = try activePool(b, status: "status", expiry: "expiresAt", label: QJSON.string(b["displayName"]) ?? "赠送 / 加购额度") { pools.append(pool) }
        }
        let total = QuotaAmount(remaining: pools.map { $0.amount.remaining }.reduce(0, +), limit: pools.map { $0.amount.limit }.reduce(0, +))
        snapshot.windows.append(QuotaWindow(
            label: pools.count > 1 ? "可用点数" : "月度额度", seconds: nil,
            remaining: total.limit > 0 ? total.remaining / total.limit * 100 : 0,
            reset: pools.count > 1 ? nil : reset, amount: total
        ))
        for pool in pools where pools.count > 1 {
            snapshot.extra.append(QuotaWindow(label: pool.label, seconds: nil,
                                              remaining: pool.amount.limit > 0 ? pool.amount.remaining / pool.amount.limit * 100 : 0,
                                              reset: pool.reset, amount: pool.amount))
        }
        if (QJSON.string(QJSON.path(v, "overageConfiguration", "overageStatus")) ?? "").uppercased() == "ENABLED",
           credit["overageCapWithPrecision"] != nil || credit["overageCap"] != nil {
            let cap = try amount(credit, "overageCapWithPrecision", "overageCap")
            if cap > 0 {
                let left = max(cap - overage, 0)
                snapshot.windows.append(QuotaWindow(label: "超额上限余量", seconds: nil, remaining: min(max(left / cap * 100, 0), 100), reset: reset,
                                                    amount: QuotaAmount(remaining: left, limit: cap)))
            }
        }
        return QuotaResult(snapshot: snapshot, owner: owner)
    }
}

// MARK: - Claude

/// Claude 不读取登录令牌、不请求远程接口（对应上游 claude_quota.rs）：
/// - Claude Code：状态栏把 Claude Code 提供的额度写到 ~/.claude/daozai-usage.json；
/// - Claude 桌面版：读取它自己的 plan-usage-history.json（按账号和组织记录）。
enum ClaudeQuota {
    static let usageFile = "daozai-usage.json"
    static let collectorFile = "daozai-statusline.js"

    static var codeDirectory: String {
        if let dir = ProcessInfo.processInfo.environment["CLAUDE_CONFIG_DIR"], !dir.isEmpty { return dir }
        return expand("~/.claude")
    }

    static var codeUsagePath: String { codeDirectory + "/" + usageFile }
    static let desktopDirectory = expand("~/Library/Application Support/Claude")
    static var desktopConfigPath: String { desktopDirectory + "/config.json" }

    static func isDesktop(_ source: String) -> Bool {
        source.hasSuffix("/config.json") || source.hasSuffix("/plan-usage-history.json")
    }

    /// ~/.claude.json 里的账号与组织（只取这两个字段）。
    static func codeIdentityPath(_ dir: String) -> String {
        let inside = dir + "/.claude.json"
        if FileManager.default.fileExists(atPath: inside) { return inside }
        if (dir as NSString).lastPathComponent == ".claude" { return dir + ".json" }
        return inside
    }

    static func codeIdentity(_ dir: String) throws -> (owner: String, org: String) {
        guard let root = QJSON.read(codeIdentityPath(dir)) as? [String: Any] else { throw QuotaFailure("请先在 Claude Code 登录订阅账号", retry: 0) }
        guard let owner = QJSON.string(QJSON.path(root, "oauthAccount", "accountUuid")),
              let org = QJSON.string(QJSON.path(root, "oauthAccount", "organizationUuid")) else {
            throw QuotaFailure("无法确认 Claude Code 本地账号", retry: 0)
        }
        return (owner, org)
    }

    static func codeSlot(_ dir: String) throws -> String {
        let id = try codeIdentity(dir)
        return "code-" + Hash.sha256("\(id.owner)|\(id.org)")
    }

    static func fetch(_ account: QuotaAccount, previous: QuotaSnapshot?) async throws -> QuotaResult {
        if isDesktop(account.source) { return try desktop(account, previous: previous) }
        let dir = (account.source as NSString).deletingLastPathComponent
        let slot = try codeSlot(dir)
        guard let data = QJSON.read(account.source) as? [String: Any] else {
            throw QuotaFailure("尚无 Claude Code 本地用量记录：请在 Claude Code 里发一条消息后刷新", retry: 120)
        }
        guard QJSON.int(data["version"]) == 1 else { throw QuotaFailure("Claude Code 本地记录格式不匹配，请重新启用本地采集", retry: 0) }
        let recorded = "code-" + Hash.sha256("\(QJSON.string(data["account"]) ?? "")|\(QJSON.string(data["organization"]) ?? "")")
        guard recorded == slot else { throw QuotaFailure("Claude Code 账号已变化，等待新账号的本地记录", retry: 120) }
        guard let at = QJSON.number(data["at"]), at > 0, at <= Date().timeIntervalSince1970 + 60 else { throw QuotaFailure("Claude 本地记录时间无效", retry: 120) }
        var snapshot = QuotaSnapshot(at: Date(timeIntervalSince1970: at))
        for (key, label, seconds) in [("five_hour", "5 小时", 18000), ("seven_day", "本周", 604_800)] {
            guard let used = QJSON.number(QJSON.path(data, "rate_limits", key, "used_percentage")), (0...100).contains(used) else { continue }
            let reset = QJSON.date(QJSON.path(data, "rate_limits", key, "resets_at"))
            // 记录里的周期已经重置过：旧百分比不再有效。
            if let reset, reset <= Date() { continue }
            snapshot.windows.append(QuotaWindow(label: label, seconds: seconds, remaining: 100 - used, reset: reset))
        }
        guard !snapshot.windows.isEmpty else { throw QuotaFailure("尚无有效的 Claude Code 本地额度，等待下一次使用", retry: 120) }
        return QuotaResult(snapshot: snapshot, owner: slot)
    }

    private static func desktop(_ account: QuotaAccount, previous: QuotaSnapshot?) throws -> QuotaResult {
        let dir = (account.source as NSString).deletingLastPathComponent
        let config = dir + "/config.json"
        guard let identity = QJSON.read(config) as? [String: Any], let owner = QJSON.string(identity["lastKnownAccountUuid"]) else {
            throw QuotaFailure("请先在 Claude 桌面版登录", retry: 0)
        }
        let loginStamp = modified(config) ?? .distantPast
        guard let history = QJSON.read(dir + "/plan-usage-history.json") as? [String: Any] else {
            throw QuotaFailure("尚无 Claude 桌面版本地用量记录，请在 Claude 桌面版打开「设置 → 用量」后刷新", retry: 300)
        }
        guard QJSON.int(history["version"]) == 2 else { throw QuotaFailure("本地记录缺少账号归属，请更新 Claude 桌面版后重试", retry: 0) }
        let now = Date().timeIntervalSince1970 * 1000
        let samples = (QJSON.array(history["samples"]) ?? []).compactMap { $0 as? [String: Any] }
            .filter { (QJSON.number($0["t"]) ?? 0) > 0 && (QJSON.number($0["t"]) ?? 0) <= now }
        guard let sample = samples.max(by: { (QJSON.number($0["t"]) ?? 0) < (QJSON.number($1["t"]) ?? 0) }),
              let t = QJSON.number(sample["t"]) else {
            throw QuotaFailure("请在 Claude 桌面版打开用量页面，等待当前账号产生新记录", retry: 300)
        }
        guard let org = QJSON.string(sample["org"]) else { throw QuotaFailure("本地用量记录缺少账号归属，等待 Claude 更新", retry: 300) }
        let slot = Hash.sha256("\(owner)|\(org)")
        if let expected = account.owner, expected != slot { throw QuotaFailure("Claude 本地账号已变化，请重新连接", retry: 0) }
        // 账号配置比最新记录还新：可能刚切换账号，只能回显已经核验过属于这个账号的快照。
        if Date(timeIntervalSince1970: t / 1000) <= loginStamp {
            if let previous, account.owner == slot { return QuotaResult(snapshot: previous, owner: slot) }
            throw QuotaFailure("请在 Claude 桌面版打开用量页面，等待当前账号产生新记录", retry: 300)
        }
        var snapshot = QuotaSnapshot(at: Date(timeIntervalSince1970: t / 1000))
        for (key, label, seconds) in [("fh", "5 小时", 18000), ("sd", "本周", 604_800)] {
            if let used = QJSON.number(QJSON.path(sample, "u", key)), (0...100).contains(used) {
                snapshot.windows.append(QuotaWindow(label: label, seconds: seconds, remaining: 100 - used, reset: nil))
            }
        }
        guard !snapshot.windows.isEmpty else { throw QuotaFailure("Claude 本地记录暂无可用额度", retry: 300) }
        return QuotaResult(snapshot: snapshot, owner: slot)
    }

    // MARK: 状态栏采集

    enum CollectorState: Equatable {
        case missingLogin
        case installed
        case notInstalled
        /// 已经有别的状态栏命令：不覆盖。
        case otherStatusLine
    }

    static func collectorState() -> CollectorState {
        let dir = codeDirectory
        guard (try? codeIdentity(dir)) != nil else { return .missingLogin }
        let settings = QJSON.read(dir + "/settings.json") as? [String: Any] ?? [:]
        guard let line = settings["statusLine"] as? [String: Any] else { return .notInstalled }
        return (line["command"] as? String) == collectorCommand(dir) ? .installed : .otherStatusLine
    }

    static func collectorCommand(_ dir: String) -> String {
        "/usr/bin/osascript -l JavaScript '\(dir)/\(collectorFile)'"
    }

    /// 写入采集脚本并（在没有别的状态栏配置时）登记到 Claude Code 的 settings.json。
    static func installCollector() throws {
        let dir = codeDirectory
        _ = try codeIdentity(dir)
        let settingsPath = dir + "/settings.json"
        var settings: [String: Any] = [:]
        if FileManager.default.fileExists(atPath: settingsPath) {
            guard let existing = QJSON.read(settingsPath) as? [String: Any] else {
                throw QuotaFailure("Claude Code 的 settings.json 顶层必须是 JSON 对象，请修正后重试", retry: 0)
            }
            settings = existing
        }
        let command = collectorCommand(dir)
        if let line = settings["statusLine"] as? [String: Any], (line["command"] as? String) != command {
            throw QuotaFailure("Claude Code 已有状态栏配置，岛仔没有改动它。可以把它导出的用量 JSON 写到 \(usageFile)", retry: 0)
        }
        let script = collectorScript.replacingOccurrences(of: "__DIR__", with: dir.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "'", with: "\\'"))
        do {
            try script.write(toFile: dir + "/" + collectorFile, atomically: true, encoding: .utf8)
        } catch {
            throw QuotaFailure("无法保存 Claude 本地采集脚本", retry: 0)
        }
        guard settings["statusLine"] == nil else { return }
        settings["statusLine"] = ["type": "command", "command": command]
        guard let data = try? JSONSerialization.data(withJSONObject: settings, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]) else {
            throw QuotaFailure("无法保存 Claude Code 设置", retry: 0)
        }
        do {
            try data.write(to: URL(fileURLWithPath: settingsPath), options: .atomic)
        } catch {
            throw QuotaFailure("无法更新 Claude Code 状态栏配置", retry: 0)
        }
    }

    /// 移植自岛仔 scripts/claude-statusline.ps1：只保存 Claude Code 通过标准输入提供的额度，不读取登录令牌、不联网。
    /// 用系统自带的 JavaScript for Automation 执行，不依赖 jq、Python 或 Node。
    static let collectorScript = #"""
ObjC.import('Foundation');
function readText(path) {
  var s = $.NSString.stringWithContentsOfFileEncodingError(path, $.NSUTF8StringEncoding, null);
  return s.isNil() ? null : s.js;
}
function run(argv) {
  try {
    var dir = '__DIR__';
    var input = $.NSFileHandle.fileHandleWithStandardInput.readDataToEndOfFile;
    var data = JSON.parse($.NSString.alloc.initWithDataEncoding(input, $.NSUTF8StringEncoding).js);
    var identityPath = dir + '/.claude.json';
    var fm = $.NSFileManager.defaultManager;
    if (!fm.fileExistsAtPath(identityPath) && dir.split('/').pop() === '.claude') { identityPath = dir + '.json'; }
    var identity = JSON.parse(readText(identityPath) || '{}');
    var account = identity.oauthAccount || {};
    var limits = {};
    var count = 0;
    ['five_hour', 'seven_day'].forEach(function (key) {
      var w = data.rate_limits && data.rate_limits[key];
      if (w && typeof w.used_percentage === 'number' && w.used_percentage >= 0 && w.used_percentage <= 100) {
        limits[key] = { used_percentage: w.used_percentage, resets_at: w.resets_at };
        count += 1;
      }
    });
    if (count > 0 && account.accountUuid && account.organizationUuid) {
      var record = { version: 1, account: account.accountUuid, organization: account.organizationUuid,
                     at: Math.floor(Date.now() / 1000), rate_limits: limits };
      $(JSON.stringify(record)).writeToFileAtomicallyEncodingError(dir + '/daozai-usage.json', true, $.NSUTF8StringEncoding, null);
    }
    var parts = [];
    if (data.model && data.model.display_name) { parts.push(data.model.display_name); }
    if (limits.five_hour) { parts.push('5h: ' + limits.five_hour.used_percentage + '%'); }
    if (limits.seven_day) { parts.push('7d: ' + limits.seven_day.used_percentage + '%'); }
    return parts.join(' | ');
  } catch (e) {
    return '';
  }
}
"""#
}

// MARK: - Antigravity

/// Antigravity：调用已登录的官方 CLI（agy）执行只读的 /usage、/credits 报告（对应上游 antigravity_quota）。
enum AntigravityQuota {
    static var candidatePaths: [String] {
        // 固定路径按安装方式覆盖：独立安装包、IDE 内置 CLI（实测布局是 ~/.antigravity/antigravity/bin，
        // 不是 ~/.antigravity/bin）、常见包管理器。
        var paths = [
            "~/.local/bin/agy", "~/.agy/bin/agy",
            "~/.antigravity/bin/agy", "~/.antigravity/antigravity/bin/agy",
            "~/.antigravity-ide/bin/agy", "~/.antigravity-ide/antigravity-ide/bin/agy",
            "/opt/homebrew/bin/agy", "/usr/local/bin/agy",
            "/Applications/Antigravity.app/Contents/Resources/app/bin/agy",
        ].map(expand)
        for dir in (ProcessInfo.processInfo.environment["PATH"] ?? "").split(separator: ":") {
            paths.append(String(dir) + "/agy")
        }
        return paths
    }

    /// GUI App 由 Finder / 登录项启动时，不会继承 .zshrc、.zprofile 里追加的 PATH（那些只在交互式/登录 shell 里生效），
    /// 所以常驻路径表 + 当前环境变量 PATH 都扫不到时，再问一次用户自己的登录 shell「agy 到底在哪」——
    /// 这和 VS Code「code」命令、Antigravity IDE 自己查找 CLI 的办法一样。5 秒超时，找不到就算了，不影响其它发现方式。
    private static func resolveViaLoginShell() -> String? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/zsh")
        process.arguments = ["-l", "-c", "command -v agy"]
        process.standardInput = FileHandle.nullDevice
        let out = Pipe()
        process.standardOutput = out
        process.standardError = FileHandle.nullDevice
        let done = DispatchSemaphore(value: 0)
        process.terminationHandler = { _ in done.signal() }
        do { try process.run() } catch { return nil }
        // 读管道放在等待之前的后台线程：先调用 readDataToEndOfFile 再等退出，万一子进程卡住会连带卡死这里。
        final class DataBox: @unchecked Sendable { var data = Data() }
        let box = DataBox()
        DispatchQueue.global().async { box.data = out.fileHandleForReading.readDataToEndOfFile() }
        guard done.wait(timeout: .now() + 5) == .success else {
            process.terminate()
            return nil
        }
        guard process.terminationStatus == 0 else { return nil }
        let text = String(decoding: box.data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
            .split(separator: "\n").first.map(String.init) ?? ""
        guard text.hasPrefix("/"), FileManager.default.isExecutableFile(atPath: text) else { return nil }
        return text
    }

    static func discover() -> String? {
        candidatePaths.first { FileManager.default.isExecutableFile(atPath: $0) } ?? resolveViaLoginShell()
    }

    struct Output { var code: Int32; var stdout: Data; var stderr: Data }
    private final class DataBox: @unchecked Sendable { var data = Data() }

    /// GUI App 继承的环境变量常常比交互式终端里的「瘦」：没有 .zshrc/.zprofile 追加的 PATH，
    /// 有些 CLI（包括 agy）靠这些目录找自己的依赖、靠 HOME 算日志目录，缺了可能产生跟终端里不一样的奇怪报错。
    /// 这里补全常见安装目录，并显式带上 HOME，不依赖进程原本继承到的环境。
    private static func environment() -> [String: String] {
        var env = ProcessInfo.processInfo.environment
        let extra = ["~/.local/bin", "~/.antigravity/antigravity/bin", "~/.antigravity-ide/antigravity-ide/bin",
                     "/opt/homebrew/bin", "/usr/local/bin"].map(expand)
        let existing = Set((env["PATH"] ?? "").split(separator: ":").map(String.init))
        env["PATH"] = (extra.filter { !existing.contains($0) } + (env["PATH"].map { [$0] } ?? [])).joined(separator: ":")
        if env["HOME"] == nil || env["HOME"]?.isEmpty == true { env["HOME"] = NSHomeDirectory() }
        return env
    }

    static func run(_ exe: String, _ arguments: [String], timeout: TimeInterval) async throws -> Output {
        try Task.checkCancellation()
        return try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .utility).async {
                let process = Process()
                // CLI 的 print 模式也可能唤起 Google 登录。仅允许 CLI 和它读取钥匙串用的
                // security 子进程，并拦住 LaunchServices 和 Apple Events。
                let cli = URL(fileURLWithPath: exe).resolvingSymlinksInPath().path
                let profile = #"""
                (version 1)
                (allow default)
                (deny process-exec)
                (allow process-exec (literal (param "DAOZAI_QUOTA_CLI")) (literal "/usr/bin/security"))
                (deny mach-lookup (global-name-regex #"^com\.apple\.(lsd|launchservices)(\.|$)"))
                (deny appleevent-send)
                """#
                process.executableURL = URL(fileURLWithPath: "/usr/bin/sandbox-exec")
                process.arguments = ["-p", profile, "-D", "DAOZAI_QUOTA_CLI=\(cli)", cli] + arguments
                var env = environment()
                env["AGY_CLI_DISABLE_AUTO_UPDATE"] = "1"
                env["AGY_CLI_NONINTERACTIVE_HEADLESS"] = "1"
                process.environment = env
                // 不用临时目录：CLI 可能按当前目录猜测要创建的日志/缓存路径，家目录是它平时在终端里运行时最熟悉的环境。
                process.currentDirectoryURL = URL(fileURLWithPath: NSHomeDirectory())
                let out = Pipe(), err = Pipe()
                process.standardOutput = out
                process.standardError = err
                process.standardInput = FileHandle.nullDevice
                let done = DispatchSemaphore(value: 0)
                process.terminationHandler = { _ in done.signal() }
                do { try process.run() } catch {
                    continuation.resume(throwing: QuotaFailure("无法运行 Antigravity CLI，请检查安装", retry: 0))
                    return
                }
                // 读管道放在等待之前的后台线程，输出很多时不会卡住子进程。
                let stdout = DataBox(), stderr = DataBox()
                let group = DispatchGroup()
                group.enter()
                DispatchQueue.global().async { stdout.data = out.fileHandleForReading.readDataToEndOfFile(); group.leave() }
                group.enter()
                DispatchQueue.global().async { stderr.data = err.fileHandleForReading.readDataToEndOfFile(); group.leave() }
                let deadline = DispatchTime.now() + timeout
                guard done.wait(timeout: deadline) == .success, group.wait(timeout: deadline) == .success else {
                    if process.isRunning { process.terminate() }
                    continuation.resume(throwing: QuotaFailure("Antigravity 连接超时，请检查网络或 VPN"))
                    return
                }
                continuation.resume(returning: Output(code: process.terminationStatus, stdout: stdout.data, stderr: stderr.data))
            }
        }
    }

    static func supportsReport(_ version: Data) -> Bool {
        let line = String(decoding: version, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines).split(separator: "\n").first.map(String.init) ?? ""
        var text = line
        for prefix in ["Antigravity CLI version ", "Antigravity CLI ", "agy version ", "agy "] where text.hasPrefix(prefix) {
            text = String(text.dropFirst(prefix.count))
            break
        }
        text = text.trimmingCharacters(in: .whitespaces)
        if text.hasPrefix("v") { text.removeFirst() }
        if let plus = text.firstIndex(of: "+") { text = String(text[..<plus]) }
        let numbers = text.split(separator: ".").compactMap { Int($0) }
        guard numbers.count == 3, text.split(separator: ".").count == 3 else { return false }
        return (numbers[0], numbers[1], numbers[2]) >= (1, 1, 11)
    }

    private static func settingsDirectories() -> [String] {
        var dirs = [expand("~/.gemini/antigravity-cli")]
        if let root = ProcessInfo.processInfo.environment["ANTIGRAVITY_HOME"], !root.isEmpty {
            dirs += [root, root + "/antigravity-cli"]
        }
        return dirs
    }

    static func checkSettings() throws {
        for dir in settingsDirectories() {
            let file = dir + "/settings.json"
            guard FileManager.default.fileExists(atPath: file) else { continue }
            guard let settings = QJSON.read(file) as? [String: Any] else { throw QuotaFailure("无法核对 Antigravity CLI 的斜杠命令设置，请检查 CLI 设置", retry: 0) }
            if QJSON.bool(settings["disableSlashCommands"]) == true { throw QuotaFailure("请在 Antigravity CLI 启用斜杠命令后刷新", retry: 0) }
        }
    }

    /// 如果 settings.json 里把 modelProvider 固定成了第三方/独立提供方（如 "gemini"），
    /// 但本机同时存在官方 OAuth 登录凭据（antigravity-oauth-token），
    /// 直接调用 `agy /usage` 会因为缺少 GEMINI_API_KEY 等环境变量而拒跑。
    /// 此时在本次只读查询中通过 `--settings '{"modelProvider":""}'` 临时切回默认后端，不改写用户的 settings.json。
    private static func shouldForceDefaultBackend() -> Bool {
        let fm = FileManager.default
        for dir in settingsDirectories() {
            let settingsFile = dir + "/settings.json"
            let oauthFile = dir + "/antigravity-oauth-token"
            guard fm.fileExists(atPath: settingsFile), fm.fileExists(atPath: oauthFile),
                  let settings = QJSON.read(settingsFile) as? [String: Any],
                  let provider = QJSON.string(settings["modelProvider"]), !provider.isEmpty else { continue }
            return true
        }
        return false
    }

    static func isModelProviderConflict(_ output: Output, _ json: [String: Any]?) -> Bool {
        let combined = [
            String(decoding: output.stderr, as: UTF8.self),
            String(decoding: output.stdout, as: UTF8.self),
            QJSON.string(json?["error"]) ?? "",
            QJSON.string(json?["response"]) ?? "",
        ].joined(separator: "\n").lowercased()
        guard combined.contains("modelprovider") else { return false }
        return combined.contains("settings.json") || combined.contains("api_key") || combined.contains("default backend")
    }

    static func reportArguments(_ command: String, forceDefaultBackend: Bool) -> [String] {
        var args: [String] = []
        if forceDefaultBackend {
            args += ["--settings", #"{"modelProvider":""}"#]
        }
        args += ["--disable-slash-commands=false", "-p", "/\(command)", "--output-format", "json"]
        return args
    }

    enum Mode: String {
        case workspace = "Workspace 暂无可读取额度", workspaceDenied = "组织未开放访问", enterprise = "企业共享额度"
        case cloud = "Google Cloud 按量计费", apiKey = "API Key 模式"
    }

    enum ReportError: Error { case login, mode(Mode), temporary(String), rateLimit }

    static func classify(_ output: Output, _ json: [String: Any]?) -> ReportError {
        var diagnostic = String(decoding: output.stderr, as: UTF8.self)
        diagnostic += "\n" + (QJSON.string(json?["error"]) ?? "") + "\n" + (QJSON.string(json?["response"]) ?? "")
        if output.code != 0 && json == nil { diagnostic += "\n" + String(decoding: output.stdout, as: UTF8.self) }
        let text = diagnostic.lowercased()
        func has(_ words: [String]) -> Bool { words.contains { text.contains($0) } }
        let unavailable = ["no quota", "not available", "not supported"]
        if has(["ai studio"]) && has(["api key", "gemini_api_key"]) { return .mode(.apiKey) }
        if has(["modelprovider"]) && has(["api_key", "settings.json", "default backend"]) { return .mode(.apiKey) }
        if has(["workspace", "organization", "administrator"]) && has(["has disabled access", "access is disabled", "turned off access"]) { return .mode(.workspaceDenied) }
        if has(["pay-as-you-go", "pay as you go"]) && has(unavailable) { return .mode(.cloud) }
        if has(["enterprise", "business account"]) && has(unavailable) { return .mode(.enterprise) }
        if has(["workspace account"]) && has(unavailable) { return .mode(.workspace) }
        if has(["status code 429", "too many requests", "resource_exhausted"]) { return .rateLimit }
        // CLI 可能同时给出通用超时和明确的登录要求，后者优先。
        if has(["run 'agy' to log in", "invalid_grant", "token expired"]) { return .login }
        if has(["timeout", "timed out", "deadline exceeded", "no such host", "dial tcp", "network is unreachable",
                "connection refused", "connection reset", "failed to refresh token", "tls handshake", "proxyconnect"]) {
            return .temporary("无法连接 Antigravity 额度服务，请检查网络或 VPN")
        }
        if has(["authentication required", "not logged in", "not signed in", "login required", "unauthenticated",
                "please sign in", "please authenticate", "sign in to continue", "accounts.google.com/o/oauth",
                "browser login", "oauth authorization required"]) {
            return .login
        }
        return .temporary("Antigravity CLI 未能返回额度，请检查连接后重试")
    }

    private static func parseReportOutput(_ output: Output) -> [String: Any]? {
        var data = output.stdout
        if data.starts(with: [0xEF, 0xBB, 0xBF]) { data = data.dropFirst(3) }
        return QJSON.parse(data) as? [String: Any]
    }

    static func report(_ exe: String, _ command: String) async throws -> [String: Any] {
        let preferDefaultBackend = shouldForceDefaultBackend()
        let first = try await run(exe, reportArguments(command, forceDefaultBackend: preferDefaultBackend), timeout: 20)
        let firstJSON = parseReportOutput(first)
        if first.code == 0, let firstJSON, reportData(firstJSON, command) != nil { return firstJSON }

        // 两种回退场景：
        // 1. 预判后带了 --settings 但旧版 CLI 不认识该参数时，回退不带 --settings 再试一次；
        // 2. 默认调用遇到 settings.json 里 modelProvider 与缺少 API Key 冲突时，临时切回默认后端重试。
        let shouldRetryWithToggle: Bool
        if preferDefaultBackend {
            let errText = String(decoding: first.stderr, as: UTF8.self).lowercased()
            shouldRetryWithToggle = errText.contains("--settings")
                && (errText.contains("unknown flag") || errText.contains("flag provided but not defined"))
        } else {
            shouldRetryWithToggle = isModelProviderConflict(first, firstJSON)
        }
        if shouldRetryWithToggle {
            let second = try await run(exe, reportArguments(command, forceDefaultBackend: !preferDefaultBackend), timeout: 20)
            let secondJSON = parseReportOutput(second)
            if second.code == 0, let secondJSON, reportData(secondJSON, command) != nil { return secondJSON }
            throw classify(second, secondJSON)
        }
        throw classify(first, firstJSON)
    }

    static func reportData(_ report: [String: Any], _ name: String) -> [String: Any]? {
        guard let command = report["command"] as? [String: Any],
              (report["status"] as? String) == "SUCCESS",
              QJSON.int(report["num_turns"]) == 0,
              (command["name"] as? String) == name else { return nil }
        if let total = QJSON.path(report, "usage", "total_tokens"), QJSON.int(total) != 0 { return nil }
        return command["data"] as? [String: Any]
    }

    private static func display(_ value: Any?) -> String? {
        guard let text = QJSON.string(value), text.count <= 128, !text.unicodeScalars.contains(where: { $0.value < 32 }) else { return nil }
        return text
    }

    /// 对应上游 parse.rs 的 `usage`。
    static func parseUsage(_ report: [String: Any]) throws -> (windows: [QuotaWindow], unavailable: [String]) {
        guard let data = reportData(report, "usage") else { throw QuotaFailure("Antigravity CLI 未返回有效的额度报告") }
        let groups: [[String: Any]]
        switch data["groups"] {
        case nil, is NSNull: groups = []
        case let list as [[String: Any]]: groups = list
        default: throw QuotaFailure("Antigravity CLI 未返回有效的额度报告")
        }
        let known: [String: (String, Int)] = [
            "gemini-5h": ("Gemini", 18000), "gemini-weekly": ("Gemini", 604_800),
            "3p-5h": ("Claude/GPT", 18000), "3p-weekly": ("Claude/GPT", 604_800),
            "gemini-argon-5h": ("Argon", 18000), "gemini-argon-wtu-weekly": ("Argon", 604_800), "gemini-argon-weekly": ("Argon", 604_800),
        ]
        var windows: [QuotaWindow] = []
        var unavailable: [String] = []
        for group in groups {
            guard let buckets = group["buckets"] as? [[String: Any]] else { continue }
            let groupName = display(group["name"])
            for bucket in buckets {
                guard let id = display(bucket["id"]) else { continue }
                let cadence = display(bucket["window"])
                let seconds: Int?
                switch cadence {
                case "5h"?: seconds = 18000
                case "weekly"?: seconds = 604_800
                case .some: seconds = nil
                case nil: seconds = known[id]?.1
                }
                let period: String? = seconds == 18000 ? "5 小时" : (seconds == 604_800 ? "本周" : cadence)
                let bucketName = display(bucket["name"])
                let label: String
                if let pool = known[id]?.0 {
                    label = "\(pool) \(period ?? bucketName ?? "额度")"
                } else if let groupName {
                    let detail = bucketName ?? period ?? id
                    label = groupName == detail ? groupName : "\(groupName) · \(detail)"
                } else {
                    label = bucketName ?? id
                }
                // 满额未触发计时周期时 CLI 可能返回 1970-01-01T00:00:00Z 占位值，过滤掉避免显示成已过期。
                let reset = QJSON.rfc3339(bucket["reset_time"]).flatMap { $0.timeIntervalSince1970 > 0 ? $0 : nil }
                let disabled = QJSON.bool(bucket["disabled"]) == true
                if !disabled, let fraction = QJSON.number(bucket["remaining_fraction"]), (0...1).contains(fraction) {
                    windows.append(QuotaWindow(label: label, seconds: seconds, remaining: fraction > 0 ? max(fraction * 100, 0.0001) : 0, reset: reset))
                } else {
                    unavailable.append(disabled ? "\(label)（已停用）" : label)
                }
            }
        }
        windows.sort { $0.remaining != $1.remaining ? $0.remaining < $1.remaining : ($0.seconds ?? Int.max) < ($1.seconds ?? Int.max) }
        return (windows, unavailable)
    }

    static func parseCredits(_ report: [String: Any]) -> Double? {
        QJSON.number(reportData(report, "credits")?["remaining_credits"]).flatMap { $0 >= 0 ? $0 : nil }
    }

    static func fetch(_ account: QuotaAccount) async throws -> QuotaResult {
        let exe = account.source
        guard FileManager.default.isExecutableFile(atPath: exe) else { throw QuotaFailure("找不到 Antigravity CLI，请重新连接", retry: 0) }
        let version = try await run(exe, ["--version"], timeout: 5)
        guard version.code == 0, supportsReport(version.stdout) else { throw QuotaFailure("请更新 Antigravity CLI 后再连接", retry: 0) }
        try checkSettings()
        var snapshot = QuotaSnapshot(plan: "当前 CLI 账号")
        do {
            let usage = try parseUsage(try await report(exe, "usage"))
            // 低剩余的排前面：圆环显示最紧张的两项，其余进明细。
            snapshot.windows = Array(usage.windows.prefix(2))
            snapshot.extra = Array(usage.windows.dropFirst(2))
            if !usage.unavailable.isEmpty { snapshot.note = "暂不可用：" + usage.unavailable.joined(separator: "、") }
            do {
                if let credits = parseCredits(try await report(exe, "credits")) {
                    snapshot.balances.append(QuotaBalance(label: "积分", value: credits, unit: ""))
                }
            } catch ReportError.mode(_) {
                // 部分套餐只提供周期额度。
            } catch ReportError.temporary(_) {
                // 积分接口没有返回读数时仍可使用本次的周期额度。
            }
        } catch ReportError.mode(let mode) {
            snapshot.note = mode.rawValue
        } catch ReportError.login {
            throw QuotaFailure("Antigravity 登录已失效，请在 CLI 登录后手动刷新", retry: 0)
        } catch ReportError.rateLimit {
            throw QuotaFailure("Antigravity 限制了查询频率", retry: 600, rateLimited: true)
        } catch ReportError.temporary(let message) {
            throw QuotaFailure(message)
        }
        if snapshot.isEmpty { throw QuotaFailure("暂未读到 Antigravity 额度，请稍后重试") }
        return QuotaResult(snapshot: snapshot, owner: nil)
    }
}
