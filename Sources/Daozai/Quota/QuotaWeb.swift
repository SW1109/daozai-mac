import AppKit
import CryptoKit
import Foundation
import Security

// MARK: - Gemini

/// Gemini 网页订阅额度（对应上游 gemini_quota.rs）。macOS 上用「粘贴 Cookie」连接，会话只存在钥匙串。
enum GeminiQuota {
    static let endpoint = "https://gemini.google.com/_/BardChatUi/graphql/schemas/GEMINI_WEB_GRAPHQL/executeQuery"
    static let signature = "2/dWbCvkVB0X16r9NPnxifeOAAqdCqMf0xeWvau9yPy7g="
    static let loginError = "Gemini 登录已失效，请重新复制 Cookie 连接"
    static let parseError = "Gemini 额度接口已变化，暂时无法读取"

    static func email(_ raw: String) throws -> String {
        let value = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let parts = value.split(separator: "@", omittingEmptySubsequences: false)
        guard value.count <= 254, value.unicodeScalars.allSatisfy({ $0.isASCII && !$0.properties.isWhitespace }), parts.count == 2, parts.allSatisfy({ !$0.isEmpty }) else {
            throw QuotaFailure("请填写这个 Google 账号的完整邮箱", retry: 0)
        }
        return value
    }

    static func cookie(_ raw: String) throws -> String {
        let header = try QuotaInput.cookie(raw)
        guard ["SID", "__Secure-1PSID", "__Secure-3PSID"].contains(where: { QuotaInput.cookieValue(header, $0) != nil }) else {
            throw QuotaFailure("Cookie 中没有 Google 登录会话，请重新复制", retry: 0)
        }
        return header
    }

    static func requestURL(_ email: String) -> String {
        let variables = #"{"g1Request":{"entrypoints":["GEMINI_USAGE_SETTINGS_UPGRADE_BANNER"]},"workspaceRequest":{"recommendationsForSurfaceRequests":[]}}"#
        // 签名里有 + 和 =，URLComponents 不会转义它们，所以逐项按 RFC 3986 编码。
        let e = SongMatch.urlEncode
        return "\(endpoint)?query_signature=\(e(signature))&variables=\(e(variables))&authuser=\(e(email))"
    }

    static func query(email: String, cookie: String) async throws -> QuotaSnapshot {
        var url = requestURL(email)
        // Google 会把邮箱形式的 authuser 规范化成账号编号：只跟随同站、同路径的用量查询。
        for _ in 0..<3 {
            let response = try await QuotaHTTP.send("GET", url, headers: [
                "Cookie": cookie, "Referer": "https://gemini.google.com/usage", "User-Agent": "Mozilla/5.0 Daozai",
            ], service: "Gemini")
            if (300..<400).contains(response.status) {
                guard let location = response.header("Location"), let next = URL(string: location, relativeTo: URL(string: url))?.absoluteURL,
                      next.scheme == "https", next.host == "gemini.google.com", next.port == nil || next.port == 443, next.user == nil,
                      next.path.hasSuffix("/_/BardChatUi/graphql/schemas/GEMINI_WEB_GRAPHQL/executeQuery") else {
                    throw QuotaFailure(loginError, retry: 0)
                }
                url = next.absoluteString
                continue
            }
            switch response.status {
            case 200..<300: break
            case 401, 403: throw QuotaFailure(loginError, retry: 0)
            default: throw QuotaHTTP.failure(response, service: "Gemini")
            }
            var text = String(decoding: response.data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
            if text.hasPrefix(")]}'") { text = String(text.dropFirst(4)).trimmingCharacters(in: .whitespacesAndNewlines) }
            if text.hasPrefix("<") { throw QuotaFailure(loginError, retry: 0) }
            guard let json = QJSON.parse(Data(text.utf8)) else { throw QuotaFailure(parseError) }
            return try parse(json)
        }
        throw QuotaFailure(loginError, retry: 0)
    }

    static func parse(_ json: Any) throws -> QuotaSnapshot {
        guard let list = json as? [Any] else { throw QuotaFailure(parseError) }
        guard let data = list.compactMap({ QJSON.path($0, "data") as? [String: Any] }).first(where: { $0["viewer"] != nil }) else { throw QuotaFailure(parseError) }
        if data["viewer"] is NSNull { throw QuotaFailure(loginError, retry: 0) }
        guard let usage = QJSON.path(data, "viewer", "rpcs", "getUsageInfo") as? [String: Any], let pools = usage["pools"] as? [[String: Any]] else { throw QuotaFailure(parseError) }
        var s = QuotaSnapshot(plan: (usage["subscriptionTier"] as? String) == "TIER1" ? "AI Pro" : "")
        for (kind, seconds, label) in [("GXU_FIVE_HOURLY", 18000, "5 小时"), ("GXU_WEEKLY", 604_800, "本周")] {
            guard let pool = pools.first(where: { ($0["poolType"] as? String) == kind }),
                  let used = pool["percentageUsed"] as? Double, used.isFinite, used >= 0 else { continue }
            s.windows.append(QuotaWindow(label: label, seconds: seconds, remaining: min(max(100 - used * 100, 0), 100), reset: QJSON.date(QJSON.path(pool, "gxu", "windowRefreshesAt"))))
        }
        guard !s.windows.isEmpty else { throw QuotaFailure("此 Google 账号暂未提供 Gemini 订阅额度") }
        return s
    }

    static func fetch(_ account: QuotaAccount) async throws -> QuotaResult {
        let session = try QuotaVault.requireJSON(account)
        let mail = try email(session["email"] as? String ?? "")
        let snapshot = try await query(email: mail, cookie: try cookie(session["cookie"] as? String ?? ""))
        return QuotaResult(snapshot: snapshot, owner: Hash.sha256(mail))
    }
}

// MARK: - 豆包

/// 豆包网页会员额度（对应上游 doubao_quota.rs）。macOS 上用「粘贴 Cookie」连接。
enum DoubaoQuota {
    static let endpoint = "https://www.doubao.com/alice/commerce/sale/subscription/quota/summary/"
    static let loginError = "豆包登录已失效，请重新复制 Cookie 连接"
    static let parseError = "豆包额度接口已变化，暂时无法读取"

    static func cookie(_ raw: String) throws -> String {
        let header = try QuotaInput.cookie(raw)
        let sessions = header.split(separator: ";").compactMap { part -> String? in
            let pair = part.split(separator: "=", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
            return pair.count == 2 && pair[0] == "sessionid" ? pair[1] : nil
        }
        guard sessions.count == 1, sessions[0].count == 32, sessions[0].unicodeScalars.allSatisfy({ CharacterSet(charactersIn: "0123456789abcdefABCDEF").contains($0) }) else {
            throw QuotaFailure("Cookie 中没有唯一有效的豆包 sessionid，请重新复制", retry: 0)
        }
        return header
    }

    static func query(cookie: String) async throws -> QuotaSnapshot {
        let response = try await QuotaHTTP.send("POST", endpoint, headers: [
            "Cookie": cookie, "Origin": "https://www.doubao.com", "Referer": "https://www.doubao.com/member/quota-management",
            "Accept": "application/json, text/plain, */*", "Content-Type": "application/json",
            "User-Agent": "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/147.0.0.0 Safari/537.36",
        ], body: Data(#"{"product_line":"membership"}"#.utf8), service: "豆包额度服务")
        if (300..<400).contains(response.status) || [401, 403].contains(response.status) { throw QuotaFailure(loginError, retry: 0) }
        guard response.ok else { throw QuotaHTTP.failure(response, service: "豆包") }
        guard let json = response.json else { throw QuotaFailure(parseError) }
        return try parse(json)
    }

    private static func amount(_ value: Any?) -> Double? {
        if let s = value as? String { return Double(s.replacingOccurrences(of: ",", with: "").trimmingCharacters(in: .whitespaces)).flatMap { $0 >= 0 ? $0 : nil } }
        return QJSON.number(value).flatMap { $0 >= 0 ? $0 : nil }
    }

    private static func window(_ limit: [String: Any]) -> QuotaWindow? {
        let seconds: Int?
        switch QJSON.int(limit["window_type"]) {
        case 1?: seconds = 18000
        case 2?: seconds = 604_800
        case 3?: seconds = nil
        default: return nil
        }
        let used: Double
        if QJSON.bool(limit["usage_exhausted"]) == true {
            used = 100
        } else if amount(limit["total_amount"]) == 0 {
            return nil
        } else if let p = amount(limit["used_percent"]) {
            used = p
        } else if let u = amount(limit["used_amount"]), let t = amount(limit["total_amount"]), t > 0 {
            used = u / t * 100
        } else {
            return nil
        }
        let reset = seconds == nil ? nil : QJSON.int(limit["end_time"]).flatMap { $0 > 0 ? Date(timeIntervalSince1970: Double($0 >= 100_000_000_000 ? $0 / 1000 : $0)) : nil }
        let label = seconds == 18000 ? "5 小时" : (seconds == 604_800 ? "本周" : "其他额度")
        return QuotaWindow(label: label, seconds: seconds, remaining: min(max(100 - used, 0), 100), reset: reset)
    }

    static func parse(_ json: Any) throws -> QuotaSnapshot {
        guard let value = json as? [String: Any] else { throw QuotaFailure(parseError) }
        if let codeValue = value["code"] {
            guard let code = QJSON.int(codeValue) else { throw QuotaFailure(parseError) }
            if code == 710_012_001 { throw QuotaFailure(loginError, retry: 0) }
            if code != 0 { throw QuotaFailure("豆包额度服务返回错误（\(code)）") }
        }
        guard let data = value["data"] as? [String: Any] else { throw QuotaFailure(loginError, retry: 0) }
        var windows: [QuotaWindow] = [], extra: [QuotaWindow] = []
        for section in ["window_limit_section", "incentive_quota_section"] {
            for group in (QJSON.path(data, section, "window_limit_groups") as? [[String: Any]]) ?? [] {
                for limit in (group["window_limits"] as? [[String: Any]]) ?? [] {
                    guard var w = window(limit) else { continue }
                    if section == "incentive_quota_section" { w.label = w.seconds != nil ? "活动 · \(w.label)" : "活动额度" }
                    if let name = QJSON.string(group["feature_group_name"]) { w.label = "\(name) · \(w.label)" }
                    if section == "incentive_quota_section" || QJSON.int(limit["window_type"]) == 3 { extra.append(w) } else { windows.append(w) }
                }
            }
        }
        // 同一周期有多个权益池时，圆环保留限制最紧的一项，其余进明细。
        windows.sort { ($0.seconds ?? Int.max, $0.remaining) < ($1.seconds ?? Int.max, $1.remaining) }
        var primary: [QuotaWindow] = []
        for w in windows {
            if primary.contains(where: { $0.seconds == w.seconds }) { extra.append(w) } else { primary.append(w) }
        }
        if primary.isEmpty {
            guard !extra.isEmpty else { throw QuotaFailure("豆包账号暂未提供可读取的订阅额度") }
            primary = extra
            extra = []
        }
        var plan = QJSON.string(QJSON.path(data, "current_subscription", "display", "short_name")) ?? QJSON.string(QJSON.path(data, "current_subscription", "display", "product_name")) ?? ""
        if plan.hasPrefix("豆包") { plan = String(plan.dropFirst(2)).trimmingCharacters(in: .whitespaces) }
        return QuotaSnapshot(plan: plan, windows: primary, extra: extra)
    }

    static func fetch(_ account: QuotaAccount) async throws -> QuotaResult {
        let header = try cookie(try QuotaVault.require(account))
        let owner = (QuotaInput.cookieValue(header, "uid_tt") ?? QuotaInput.cookieValue(header, "sessionid")).map(Hash.sha256)
        return QuotaResult(snapshot: try await query(cookie: header), owner: owner)
    }
}

// MARK: - Grok Bot

/// Grok Bot 周额度（对应上游 grok_quota.rs）。macOS 上只用浏览器授权（PKCE），授权保存在钥匙串，过期前自动续期。
enum GrokQuota {
    static let backend = "https://api2.cursor.sh"
    static let clientID = "KbZUR41cY7W6zRSdpSUJ7I7mLYBKOCmB"
    static let loginError = "Grok Bot 登录不可用，请使用浏览器重新连接"

    static func parse(_ json: Any) throws -> QuotaSnapshot {
        guard let v = json as? [String: Any] else { throw QuotaFailure("服务未返回有效的额度百分比") }
        if QJSON.bool(v["usesPooledEnterpriseAllowance"]) == true { throw QuotaFailure("企业共享额度未提供个人百分比") }
        if QJSON.bool(v["hasNonZeroIncludedLimit"]) == false { throw QuotaFailure("此账号没有可显示的套餐额度") }
        guard let used = QJSON.number(v["usagePercent"]), (0...100).contains(used) else { throw QuotaFailure("服务未返回有效的额度百分比") }
        let reset = QJSON.date(v["nextResetTimestampUtc"])
        let seconds = QJSON.date(v["currentPeriodStart"]).flatMap { start in reset.map { Int($0.timeIntervalSince(start)) } }.flatMap { $0 > 0 ? $0 : nil }
        let plan = QJSON.string(v["grokPlanLabel"]) ?? QJSON.string(v["cursorPlanName"]) ?? ""
        return QuotaSnapshot(plan: plan, windows: [QuotaWindow(label: QJSON.bool(v["isUnified"]) == true ? "共享周额度" : "本周", seconds: seconds, remaining: 100 - used, reset: reset)])
    }

    static func slot(_ token: String) throws -> String {
        guard let sub = QJSON.string(QJSON.jwtClaims(token)?["sub"]) else { throw QuotaFailure(loginError, retry: 0) }
        return Hash.sha256(sub)
    }

    static func base64URL(_ data: Data) -> String {
        data.base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
    }

    /// RFC 7636 S256。
    static func challenge(_ verifier: String) -> String {
        base64URL(Data(SHA256.hash(data: Data(verifier.utf8))))
    }

    /// 与客户端 JavaScript 一致的时间戳校验串。
    static func checksum(machine: String, millis: Int64) -> String {
        let stamp = UInt32(truncatingIfNeeded: millis / 1_000_000)
        var bytes: [UInt8] = [UInt8(truncatingIfNeeded: stamp >> 8), UInt8(truncatingIfNeeded: stamp), UInt8(truncatingIfNeeded: stamp >> 24),
                              UInt8(truncatingIfNeeded: stamp >> 16), UInt8(truncatingIfNeeded: stamp >> 8), UInt8(truncatingIfNeeded: stamp)]
        var previous: UInt8 = 165
        for i in 0..<bytes.count {
            bytes[i] = (bytes[i] ^ previous) &+ UInt8(i)
            previous = bytes[i]
        }
        return base64URL(Data(bytes)) + machine
    }

    struct Session { var token: String; var refresh: String? }

    static func session(_ value: [String: Any]) throws -> Session {
        guard let token = QJSON.string(value["accessToken"]) ?? QJSON.string(value["access_token"]) else { throw QuotaFailure(loginError, retry: 0) }
        _ = try slot(token)
        return Session(token: token, refresh: QJSON.string(value["refreshToken"]) ?? QJSON.string(value["refresh_token"]))
    }

    static func encode(_ s: Session) -> String {
        var object: [String: Any] = ["accessToken": s.token]
        if let refresh = s.refresh { object["refreshToken"] = refresh }
        return QJSON.string(fromJSON: object)
    }

    private static func usage(_ token: String) async throws -> QuotaHTTP.Response {
        let request = UUID().uuidString.lowercased()
        return try await QuotaHTTP.send("POST", "\(backend)/aiserver.v1.DashboardService/GetSandUsageStatus", headers: [
            "Authorization": "Bearer \(token)", "Content-Type": "application/json", "Connect-Protocol-Version": "1",
            "x-cursor-client-type": "sand", "x-cursor-client-version": "0.1.0",
            "x-cursor-checksum": checksum(machine: request, millis: Int64(Date().timeIntervalSince1970 * 1000)),
            "x-request-id": request, "x-sand-box-namespace": "prod", "x-ghost-mode": "true",
        ], body: Data("{}".utf8), service: "Grok Bot")
    }

    private static func renew(_ old: Session) async throws -> Session {
        guard let refresh = old.refresh else { throw QuotaFailure(loginError, retry: 0) }
        let response = try await QuotaHTTP.json("POST", "\(backend)/oauth/token",
                                                body: ["client_id": clientID, "grant_type": "refresh_token", "refresh_token": refresh], service: "Grok Bot")
        guard response.ok, let json = response.json as? [String: Any] else { throw QuotaFailure(loginError, retry: 0) }
        var next = try session(json)
        if next.refresh == nil { next.refresh = old.refresh }
        guard try slot(next.token) == slot(old.token) else { throw QuotaFailure("登录账号不一致，请重新连接", retry: 0) }
        return next
    }

    static func fetch(_ account: QuotaAccount) async throws -> QuotaResult {
        guard let ref = account.credential else { throw QuotaFailure(loginError, retry: 0) }
        var auth = try session(try QuotaVault.requireJSON(account))
        let expires = QJSON.number(QJSON.jwtClaims(auth.token)?["exp"])
        if auth.refresh != nil, let expires, expires <= Date().timeIntervalSince1970 + 120 {
            auth = try await renew(auth)
            try QuotaVault.save(encode(auth), for: ref)
        }
        var response = try await usage(auth.token)
        if response.status == 401, auth.refresh != nil {
            auth = try await renew(auth)
            try QuotaVault.save(encode(auth), for: ref)
            response = try await usage(auth.token)
        }
        switch response.status {
        case 200..<300: break
        case 401: throw QuotaFailure("Grok Bot 登录已失效（401），请重新连接", retry: 0)
        case 403: throw QuotaFailure("Grok Bot 额度请求被拒绝（403），请检查账号权限或网络代理", retry: 60)
        default: throw QuotaHTTP.failure(response, service: "Grok Bot")
        }
        guard let json = response.json else { throw QuotaFailure("Grok Bot 未返回有效数据") }
        return QuotaResult(snapshot: try parse(json), owner: try slot(auth.token))
    }

    /// 浏览器授权：打开登录页，轮询授权结果（最长 5 分钟）。返回会话与默认名称。
    static func login(cancelled: @escaping () -> Bool) async throws -> (Session, String) {
        var seed = [UInt8](repeating: 0, count: 48)
        guard SecRandomCopyBytes(kSecRandomDefault, seed.count, &seed) == errSecSuccess else { throw QuotaFailure("无法创建安全登录，请重试", retry: 0) }
        let verifier = base64URL(Data(seed[0..<32]))
        seed[38] = (seed[38] & 15) | 64
        seed[40] = (seed[40] & 63) | 128
        let hex = seed[32...].map { String(format: "%02x", $0) }.joined()
        let chars = Array(hex)
        let id = "\(String(chars[0..<8]))-\(String(chars[8..<12]))-\(String(chars[12..<16]))-\(String(chars[16..<20]))-\(String(chars[20...]))"
        let url = "https://cursor.com/loginDeepControl?challenge=\(challenge(verifier))&uuid=\(id)&mode=login&redirectTarget=sand&supportsSelectedTeamLogin=true"
        _ = await MainActor.run { NSWorkspace.shared.open(URL(string: url)!) }
        let deadline = Date().addingTimeInterval(300)
        var delay: UInt64 = 1_000_000_000
        while Date() < deadline {
            if cancelled() { throw QuotaFailure("登录已取消", retry: 0) }
            try await Task.sleep(nanoseconds: delay)
            delay = min(delay + 500_000_000, 5_000_000_000)
            guard let response = try? await QuotaHTTP.send("GET", "\(backend)/auth/poll?uuid=\(id)&verifier=\(verifier)", headers: ["Content-Type": "application/json"], service: "Grok Bot") else { continue }
            if response.status == 404 { continue }
            if [401, 403].contains(response.status) { throw QuotaFailure("登录未获授权，请重试", retry: 0) }
            guard response.ok, let json = response.json as? [String: Any] else { continue }
            let s = try session(json)
            let email = QJSON.string(QJSON.jwtClaims(s.token)?["email"])
            return (s, email.map { "Grok Bot · \($0)" } ?? "Grok Bot")
        }
        throw QuotaFailure("登录等待超时，请重试", retry: 0)
    }
}

// MARK: - WorkBuddy

/// WorkBuddy 积分（对应上游 workbuddy_quota.rs / workbuddy_login.rs）。浏览器授权登录个人账号，刷新令牌可能轮换，先保存再查询。
enum WorkBuddyQuota {
    static let origin = "https://www.codebuddy.cn"
    static let summary = "/billing/meter/get-user-resource-summary"

    struct Auth { var accessToken: String; var refreshToken: String; var domain: String; var uid: String }

    static func encode(_ a: Auth) -> String {
        QJSON.string(fromJSON: ["origin": origin, "auth": ["accessToken": a.accessToken, "refreshToken": a.refreshToken, "domain": a.domain, "uid": a.uid]])
    }

    static func decode(_ object: [String: Any]) throws -> Auth {
        guard let a = object["auth"] as? [String: Any], let token = QJSON.string(a["accessToken"]) else {
            throw QuotaFailure("保存的 WorkBuddy 会话无效，请重新连接", retry: 0)
        }
        return Auth(accessToken: token, refreshToken: a["refreshToken"] as? String ?? "", domain: a["domain"] as? String ?? "", uid: a["uid"] as? String ?? "")
    }

    static func parse(_ json: Any) throws -> QuotaSnapshot {
        guard let value = json as? [String: Any], QJSON.int(value["code"]) == 0 else { throw QuotaFailure("WorkBuddy 积分接口暂未返回结果，请稍后重试") }
        let data = value["data"] as? [String: Any] ?? [:]
        guard let rows = data["Packages"] as? [[String: Any]] else { throw QuotaFailure("积分接口缺少资源包数据") }
        var remaining = 0.0
        for row in rows {
            guard let amount = QJSON.number(row["CycleRemainCapacity"]), amount >= 0 else { throw QuotaFailure("积分余额字段无效") }
            remaining += amount
        }
        var s = QuotaSnapshot(plan: QJSON.string(data["SubscriptionPackageName"]) ?? "", balances: [QuotaBalance(label: "剩余积分", value: remaining, unit: "")])
        for group in (data["CreditGroups"] as? [[String: Any]]) ?? [] {
            let label: String
            switch group["Kind"] as? String {
            case "plan_base"?: label = "套餐"
            case "plan_bonus"?: label = "加赠"
            case "addon"?: label = "加量包"
            case "benefit"?: label = "赠送"
            default: continue
            }
            if let amount = QJSON.number(group["CycleRemainCapacity"]), amount > 0 {
                s.balances.append(QuotaBalance(label: label, value: amount, unit: ""))
            }
        }
        return s
    }

    private static func api(_ path: String, auth: Auth) async throws -> QuotaHTTP.Response {
        let headers = ["Authorization": "Bearer \(auth.accessToken)", "X-User-Id": auth.uid, "X-Domain": auth.domain, "X-Client-Platform": "web", "Content-Type": "application/json"]
        return try await QuotaHTTP.send(path == summary ? "POST" : "GET", origin + path, headers: headers, body: path == summary ? Data("{}".utf8) : nil, service: "WorkBuddy 官网")
    }

    private static func query(_ auth: Auth) async throws -> QuotaSnapshot {
        let response = try await api(summary, auth: auth)
        if response.status == 401 { throw QuotaFailure("expired", retry: 0) }
        guard response.ok, let json = response.json else { throw QuotaFailure("WorkBuddy 官网返回 \(response.status)，请稍后重试") }
        return try parse(json)
    }

    private static func refresh(_ auth: Auth) async throws -> Auth {
        let response = try await QuotaHTTP.send("POST", "\(origin)/v2/plugin/auth/token/refresh", headers: [
            "X-Refresh-Token": auth.refreshToken, "X-Auth-Refresh-Source": "plugin", "X-Domain": auth.domain, "Content-Type": "application/json",
        ], body: Data("{}".utf8), service: "WorkBuddy 官网")
        if [401, 403].contains(response.status) { throw QuotaFailure("WorkBuddy 登录已过期，请重新连接", retry: 0) }
        guard response.ok, let d = QJSON.path(response.json, "data") as? [String: Any], let token = QJSON.string(d["accessToken"]) else {
            throw QuotaFailure("WorkBuddy 授权已失效，请重新连接", retry: 0)
        }
        return Auth(accessToken: token, refreshToken: QJSON.string(d["refreshToken"]) ?? auth.refreshToken, domain: QJSON.string(d["domain"]) ?? auth.domain, uid: auth.uid)
    }

    static func fetch(_ account: QuotaAccount) async throws -> QuotaResult {
        guard let ref = account.credential else { throw QuotaFailure("请连接 WorkBuddy 账号", retry: 0) }
        var auth = try decode(try QuotaVault.requireJSON(account))
        do {
            return QuotaResult(snapshot: try await query(auth), owner: Hash.sha256(auth.uid))
        } catch let failure as QuotaFailure where failure.message == "expired" {
            guard !auth.refreshToken.isEmpty else { throw QuotaFailure("WorkBuddy 登录已过期，请重新连接", retry: 0) }
            auth = try await refresh(auth)
            // 刷新令牌可能轮换：先保存，避免网络中断丢失新令牌。
            try QuotaVault.save(encode(auth), for: ref)
            do {
                return QuotaResult(snapshot: try await query(auth), owner: Hash.sha256(auth.uid))
            } catch let again as QuotaFailure where again.message == "expired" {
                throw QuotaFailure("WorkBuddy 登录已过期，请重新连接", retry: 0)
            }
        }
    }

    /// 浏览器登录：官网生成一次性请求，岛仔轮询授权结果（最长 10 分钟），只接受个人账号。
    static func login(cancelled: @escaping () -> Bool) async throws -> (Auth, QuotaSnapshot) {
        let created = try await QuotaHTTP.send("POST", "\(origin)/v2/plugin/auth/state?platform=daozai",
                                               headers: ["X-No-Authorization": "true", "X-No-User-Id": "true", "Content-Type": "application/json"],
                                               body: Data("{}".utf8), service: "WorkBuddy 官网")
        guard let value = created.json as? [String: Any], QJSON.int(value["code"]) == 0, let data = value["data"] as? [String: Any],
              let state = QJSON.string(data["state"]), let link = data["authUrl"] as? String, let url = URL(string: link) else {
            throw QuotaFailure("WorkBuddy 暂时无法创建登录请求，请稍后重试", retry: 0)
        }
        let components = URLComponents(url: url, resolvingAgainstBaseURL: false)
        guard url.scheme == "https", url.host == "www.codebuddy.cn", url.path == "/login",
              components?.queryItems?.contains(where: { $0.name == "state" && $0.value == state }) == true else {
            throw QuotaFailure("官网登录地址与请求不匹配", retry: 0)
        }
        _ = await MainActor.run { NSWorkspace.shared.open(url) }
        var poll = URLComponents(string: "\(origin)/v2/plugin/auth/token")!
        poll.queryItems = [URLQueryItem(name: "state", value: state)]
        let deadline = Date().addingTimeInterval(600)
        while Date() < deadline {
            if cancelled() { throw QuotaFailure("已取消 WorkBuddy 登录", retry: 0) }
            try await Task.sleep(nanoseconds: 2_000_000_000)
            guard let response = try? await QuotaHTTP.send("GET", poll.url!.absoluteString, headers: ["X-No-Authorization": "true"], service: "WorkBuddy 官网") else { continue }
            guard response.ok || response.status == 400, let json = response.json as? [String: Any] else {
                throw QuotaFailure("WorkBuddy 登录请求已失效，请重新连接", retry: 0)
            }
            if QJSON.int(json["code"]) == 11217 { continue }
            guard let d = json["data"] as? [String: Any], let token = QJSON.string(d["accessToken"]) else {
                throw QuotaFailure("官网未返回有效授权，请重新连接", retry: 0)
            }
            var auth = Auth(accessToken: token, refreshToken: d["refreshToken"] as? String ?? "", domain: d["domain"] as? String ?? "", uid: "")
            let accounts = try await api("/v2/plugin/accounts", auth: auth)
            guard let list = QJSON.path(accounts.json, "data", "accounts") as? [[String: Any]] else { throw QuotaFailure("官网未返回账号列表", retry: 0) }
            guard let personal = list.first(where: { ((($0["enterpriseId"] as? String) ?? "").isEmpty) && QJSON.bool($0["isCurrentOneIdEnterprise"]) != true }),
                  let uid = QJSON.string(personal["uid"]) else {
                throw QuotaFailure("请在官网登录个人账号后重试（暂不支持企业账号）", retry: 0)
            }
            auth.uid = uid
            return (auth, try await query(auth))
        }
        throw QuotaFailure("官网登录等待超时，请重新连接", retry: 0)
    }
}
