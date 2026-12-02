import Foundation
import JavaScriptCore

// MARK: - DeepSeek

/// DeepSeek API 余额（对应上游 deepseek_quota.rs）。
enum DeepSeekQuota {
    static func query(key: String) async throws -> QuotaSnapshot {
        let response = try await QuotaHTTP.send("GET", "https://api.deepseek.com/user/balance", headers: ["Authorization": "Bearer \(key)"], service: "DeepSeek 余额服务")
        switch response.status {
        case 200..<300: break
        case 401: throw QuotaFailure("DeepSeek API Key 认证失败（401），请核对 Key", retry: 0)
        default: throw QuotaHTTP.failure(response, service: "DeepSeek")
        }
        guard let json = response.json else { throw QuotaFailure("DeepSeek 余额响应无效", retry: 30) }
        return try parse(json)
    }

    static func parse(_ json: Any) throws -> QuotaSnapshot {
        guard let v = json as? [String: Any], let available = QJSON.bool(v["is_available"]) else { throw QuotaFailure("余额响应缺少账户状态") }
        guard let rows = v["balance_infos"] as? [[String: Any]], !rows.isEmpty else { throw QuotaFailure("服务未返回余额") }
        var snapshot = QuotaSnapshot(plan: available ? "" : "账户不可用")
        var seen = Set<String>()
        for row in rows {
            guard let currency = row["currency"] as? String, ["CNY", "USD"].contains(currency) else { throw QuotaFailure("暂不支持该余额币种") }
            guard seen.insert(currency).inserted else { throw QuotaFailure("余额币种重复") }
            func amount(_ key: String) throws -> Double {
                guard let n = QJSON.number(row[key]) else { throw QuotaFailure("余额字段无效，请稍后刷新") }
                return n
            }
            let total = try amount("total_balance"), granted = try amount("granted_balance"), toppedUp = try amount("topped_up_balance")
            snapshot.balances.append(QuotaBalance(label: currency == "CNY" ? "余额" : "余额（美元）", value: total, unit: currency))
            if granted > 0 || toppedUp > 0 {
                snapshot.extra.append(QuotaWindow(label: "其中赠送 \(currency == "CNY" ? "¥" : "$")\(QuotaFormat.money(granted)) · 充值 \(currency == "CNY" ? "¥" : "$")\(QuotaFormat.money(toppedUp))",
                                                  seconds: nil, remaining: total > 0 ? 100 : 0, reset: nil))
            }
        }
        // 人民币余额排在前面。
        snapshot.balances.sort { $0.unit == "CNY" && $1.unit != "CNY" }
        return snapshot
    }
}

// MARK: - 编程套餐：GLM / MiniMax / OpenCode Go

/// 只读的订阅额度（对应上游 plan_quota.rs）。地区由用户手选，不跟随重定向、不跨区重试。
enum PlanQuota {
    enum Plan { case openCodeGo, miniMaxChina, miniMaxGlobal, glmChina, glmGlobal }

    static func plan(_ provider: QuotaProvider, region: String) -> Plan {
        switch provider {
        case .miniMax: return region == "global" ? .miniMaxGlobal : .miniMaxChina
        case .glm, .zcode: return region == "global" ? .glmGlobal : .glmChina
        default: return .openCodeGo
        }
    }

    static func endpoint(_ plan: Plan) -> String {
        switch plan {
        case .openCodeGo: return "https://opencode.ai/zen/go/v1/usage"
        case .miniMaxChina: return "https://api.minimax.cn/v1/token_plan/remains"
        case .miniMaxGlobal: return "https://api.minimax.io/v1/token_plan/remains"
        case .glmChina: return "https://open.bigmodel.cn/api/monitor/usage/quota/limit"
        case .glmGlobal: return "https://api.z.ai/api/monitor/usage/quota/limit"
        }
    }

    static func query(_ plan: Plan, key: String) async throws -> QuotaSnapshot {
        let glm = plan == .glmChina || plan == .glmGlobal
        let authorization = glm ? key : "Bearer \(key)"
        let response = try await QuotaHTTP.send("GET", endpoint(plan), headers: ["Authorization": authorization], service: glm ? "GLM 额度服务" : "套餐额度服务")
        if (300..<400).contains(response.status) { throw QuotaFailure("套餐服务发生重定向，已停止以保护密钥；请检查地区", retry: 0) }
        if !response.ok {
            if glm { throw glmError(response.json, http: response.status) }
            switch response.status {
            case 401: throw QuotaFailure("套餐密钥认证失败（401），请检查密钥和地区", retry: 0)
            case 403: throw QuotaFailure("套餐额度查询被拒绝（403），请检查套餐权限和地区", retry: 60)
            default: throw QuotaHTTP.failure(response, service: "套餐额度服务")
            }
        }
        guard let json = response.json else { throw QuotaFailure("套餐额度响应不是有效 JSON", retry: 30) }
        return try parse(plan, json)
    }

    /// GLM 的业务码比 HTTP 状态更准确（429 也可能表示套餐到期）。服务端原文不进界面。
    static func glmError(_ json: Any?, http: Int?) -> QuotaFailure {
        let v = json as? [String: Any] ?? [:]
        let code = QJSON.int(QJSON.path(v, "error", "code")) ?? QJSON.int(v["code"])
        let reason = (QJSON.string(v["msg"]) ?? QJSON.string(v["message"]) ?? QJSON.string(QJSON.path(v, "error", "message")) ?? "").lowercased()
        switch code {
        case 1003?: return QuotaFailure("GLM 密钥已过期，请在所选地区控制台重新获取套餐 Key", retry: 0)
        case 401?, 1000?, 1001?: return QuotaFailure("GLM 密钥认证失败，请核对 Key、有效期及所选地区", retry: 0)
        case 1005?: return QuotaFailure("GLM 账号需要二次认证，请在所选地区控制台完成验证后重试", retry: 60)
        case 403?, 1220?: return QuotaFailure("GLM 额度查询无权限，请核对所选地区及 Coding Plan 套餐 Key", retry: 60)
        case 1309?, 1314?: return QuotaFailure("GLM 套餐已到期或失效，请在所选地区控制台核对套餐状态", retry: 60)
        case 1315?: return QuotaFailure("GLM 密钥类型不匹配，请使用当前地区 Coding Plan 的套餐 Key", retry: 60)
        case 1311?: return QuotaFailure("GLM 套餐权限不足，请在所选地区控制台核对套餐权益", retry: 60)
        case 1113?: return QuotaFailure("GLM 账号当前欠费，请在所选地区控制台核对账户状态", retry: 60)
        case 429?, 1302?: return QuotaFailure("GLM 额度查询过于频繁", retry: 180, rateLimited: true)
        case 1305?: return QuotaFailure("GLM 服务当前繁忙，请稍后重试", retry: 180)
        case 1308?, 1310?, 1316?, 1317?, 1318?, 1319?, 1320?, 1321?: return QuotaFailure("GLM 当前套餐额度已用尽，请在控制台查看恢复时间", retry: 180)
        default: break
        }
        if ["不存在coding plan", "不存在 coding plan", "no coding plan", "coding plan not found", "未开通coding plan", "套餐不存在"].contains(where: { reason.contains($0) }) {
            return QuotaFailure("GLM 未查询到有效的 Coding Plan，请确认套餐已开通并使用套餐 Key", retry: 60)
        }
        if reason.contains("token expired") || reason.contains("invalid api key") {
            return QuotaFailure("GLM 密钥无效或已过期，请重新获取套餐 Key 并核对所选地区", retry: 0)
        }
        switch http {
        case 401?: return QuotaFailure("GLM 密钥认证失败，请核对 Key、有效期及所选地区", retry: 0)
        case 403?: return QuotaFailure("GLM 额度查询被拒绝（403），请检查账号权限、地区和网络访问情况", retry: 60)
        case 429?: return QuotaFailure("GLM 额度查询过于频繁", retry: 180, rateLimited: true)
        case let status?: return QuotaFailure("GLM 额度服务暂不可用（HTTP \(status)），请稍后重试", retry: 30)
        case nil:
            if let code, code < 10000 { return QuotaFailure("GLM 额度查询失败（业务码 \(code)），请到所选地区控制台核对套餐状态", retry: 30) }
            return QuotaFailure("GLM 额度查询失败，请到所选地区控制台核对套餐 Key 和套餐状态", retry: 30)
        }
    }

    private static func nonNegative(_ value: Any?) -> Double? { QJSON.number(value).flatMap { $0 >= 0 ? $0 : nil } }
    private static func percent(_ value: Any?) -> Double? { nonNegative(value).flatMap { $0 <= 100 ? $0 : nil } }
    private static func millis(_ value: Any?) -> Date? {
        guard let n = nonNegative(value), n >= 1_000_000_000_000, n <= 253_402_300_799_000 else { return nil }
        return Date(timeIntervalSince1970: n / 1000)
    }

    static func parse(_ plan: Plan, _ json: Any) throws -> QuotaSnapshot {
        guard let v = json as? [String: Any] else { throw QuotaFailure("套餐额度响应不是有效 JSON") }
        var s = QuotaSnapshot()
        switch plan {
        case .openCodeGo:
            if v["error"] != nil && !(v["error"] is NSNull) { throw QuotaFailure("OpenCode Go 未返回可用套餐额度") }
            s.plan = "订阅额度"
            // 接口没有公布滚动周期的长度：保持服务端顺序，不推断周期。
            for (key, label) in [("rolling", "滚动"), ("weekly", "本周"), ("monthly", "本月")] {
                if let p = percent(QJSON.path(v, "usage", key, "percent")) {
                    s.windows.append(QuotaWindow(label: label, seconds: nil, remaining: 100 - p, reset: QJSON.rfc3339(QJSON.path(v, "usage", key, "resetsAt"))))
                }
            }
        case .miniMaxChina, .miniMaxGlobal:
            if let code = QJSON.path(v, "base_resp", "status_code"), QJSON.number(code) != 0 {
                throw QuotaFailure("MiniMax 未返回可用套餐额度，请检查套餐密钥和地区")
            }
            s.plan = "编程套餐"
            guard let rows = v["model_remains"] as? [[String: Any]] else { throw QuotaFailure("MiniMax 额度响应缺少模型列表") }
            // general 是当前套餐的共享额度池；旧版本用 MiniMax-M*。不把重叠的池相加。
            guard let row = rows.first(where: { ($0["model_name"] as? String) == "general" }) ?? rows.first(where: { ($0["model_name"] as? String) == "MiniMax-M*" }) else {
                throw QuotaFailure("MiniMax 未返回可识别的编程套餐额度")
            }
            for (prefix, start, end, label) in [("current_interval", "start_time", "end_time", "当前周期"), ("current_weekly", "weekly_start_time", "weekly_end_time", "本周")] {
                guard var p = miniMaxPercent(row, prefix) else { continue }
                if prefix == "current_weekly", row["weekly_boost_permille"] != nil, !(row["weekly_boost_permille"] is NSNull) {
                    guard let boost = nonNegative(row["weekly_boost_permille"]), boost > 0, boost <= 10000 else { throw QuotaFailure("MiniMax 周额度倍率无效") }
                    p *= boost / 1000
                }
                let reset = millis(row[end])
                let duration = millis(row[start]).flatMap { a in reset.map { Int($0.timeIntervalSince(a)) } }.flatMap { $0 > 0 ? $0 : nil }
                s.windows.append(QuotaWindow(label: label, seconds: duration, remaining: p, reset: reset))
            }
        case .glmChina, .glmGlobal:
            let failed = (v["error"] != nil && !(v["error"] is NSNull)) || QJSON.bool(v["success"]) == false
                || (v["code"] != nil && !(v["code"] is NSNull) && QJSON.number(v["code"]) != 200 && QJSON.number(v["code"]) != 0)
            if failed { throw glmError(v, http: nil) }
            let data = (v["data"] as? [String: Any]) ?? v
            guard let rows = data["limits"] as? [[String: Any]] else { throw QuotaFailure("GLM 额度响应缺少限制列表") }
            guard rows.count <= 16 else { throw QuotaFailure("GLM 返回过多额度窗口，请检查响应版本") }
            s.plan = "Coding Plan"
            for row in rows {
                guard let used = nonNegative(row["percentage"]), used <= 100 else { continue }
                let multiplier: Int?
                switch QJSON.int(row["unit"]) {
                case 1?: multiplier = 86400
                case 3?: multiplier = 3600
                case 5?: multiplier = 60
                case 6?: multiplier = 604_800
                default: multiplier = nil
                }
                let seconds = QJSON.int(row["number"]).flatMap { $0 > 0 ? $0 : nil }.flatMap { n in multiplier.map { n * $0 } }
                let reset = QJSON.int(row["nextResetTime"]).flatMap { $0 > 0 ? Date(timeIntervalSince1970: Double($0 > 10_000_000_000 ? $0 / 1000 : $0)) : nil }
                switch row["type"] as? String {
                case "TOKENS_LIMIT"?, "CREDIT_LIMIT"?:
                    s.windows.append(QuotaWindow(label: QuotaFormat.cadence(seconds), seconds: seconds, remaining: 100 - used, reset: reset))
                case "TIME_LIMIT"?:
                    s.extra.append(QuotaWindow(label: "工具调用", seconds: seconds, remaining: 100 - used, reset: reset))
                default: break
                }
            }
            guard !s.windows.isEmpty else { throw QuotaFailure("GLM 未返回可识别的编程额度（工具额度不能代替编程额度）") }
            if let level = QJSON.string(data["level"]), level.count <= 64 { s.plan = level }
        }
        guard !s.windows.isEmpty || !s.extra.isEmpty else { throw QuotaFailure("服务未返回可识别的有限套餐额度；未知或无限额度不显示为零") }
        return s
    }

    private static func miniMaxPercent(_ row: [String: Any], _ prefix: String) -> Double? {
        // 明确的无限或未知状态无法画成有限的圆环。
        if let status = row["\(prefix)_status"], !(status is NSNull), ![1, 2].contains(QJSON.int(status) ?? -1) { return nil }
        if let explicit = row["\(prefix)_remaining_percent"], !(explicit is NSNull) { return percent(explicit) }
        // 旧协议：usage_count 是「剩余」而不是「已用」；总数为 0 表示未知。
        guard let total = nonNegative(row["\(prefix)_total_count"]), total > 0,
              let remaining = nonNegative(row["\(prefix)_usage_count"]), remaining <= total else { return nil }
        return remaining / total * 100
    }
}

// MARK: - 中转站

/// 中转站额度协议（对应上游 relay_quota.rs）。站点配额不擅自换算成金额。
enum RelayQuota {
    enum Kind: String, CaseIterable, Identifiable {
        case auto, newApi, newApiUser, oneApi, sub2Api, general, custom
        var id: String { rawValue }
        var label: String {
            switch self {
            case .auto: return "自动识别"
            case .newApi: return "New API（令牌额度）"
            case .newApiUser: return "New API（账户余额，用户 Token）"
            case .oneApi: return "One API / 兼容计费接口"
            case .sub2Api: return "Sub2API"
            case .general: return "通用余额（/user/balance）"
            case .custom: return "自定义查询脚本"
            }
        }
        var provider: QuotaProvider {
            switch self {
            case .auto, .newApi, .newApiUser: return .newApi
            case .oneApi: return .oneApi
            case .sub2Api: return .sub2Api
            case .general: return .relayGeneral
            case .custom: return .relayCustom
            }
        }
    }

    private static func get(_ url: String, key: String, extra: [String: String] = [:]) async throws -> Any {
        var headers = ["Authorization": "Bearer \(key)"]
        extra.forEach { headers[$0.key] = $0.value }
        let response = try await QuotaHTTP.send("GET", url, headers: headers, service: "额度站点")
        guard response.ok else { throw relayFailure(response) }
        guard let json = response.json else { throw QuotaFailure("站点未返回有效的 JSON 额度响应", retry: 30) }
        return json
    }

    static func relayFailure(_ response: QuotaHTTP.Response) -> QuotaFailure {
        switch response.status {
        case 401: return QuotaFailure("站点认证失败（401），请核对 API Key", retry: 0)
        case 403: return QuotaFailure("站点拒绝额度查询（403），请检查权限", retry: 60)
        case 404: return QuotaFailure("站点没有该额度接口（404），请核对类型、地址和版本", retry: 60)
        case 300..<400: return QuotaFailure("站点要求重定向；为保护 API Key 已停止，请填写最终 HTTPS 地址", retry: 0)
        default: return QuotaHTTP.failure(response, service: "额度站点")
        }
    }

    private static func endpoint(_ base: String, _ path: String) -> String {
        // Sub2API 的 /v1/usage：站点地址本身以 /v1 结尾时不重复拼接。
        if path == "/v1/usage", base.hasSuffix("/v1") { return String(base.dropLast(3)) + path }
        return base + path
    }

    static func query(_ kind: Kind, base: String, secret: String) async throws -> QuotaSnapshot {
        switch kind {
        case .auto: return try await detect(base: base, key: secret).1
        case .newApi: return try parseNewAPI(try await get(base + "/api/usage/token/", key: secret))
        case .newApiUser:
            guard let c = QJSON.parse(Data(secret.utf8)) as? [String: Any], let token = c["access_token"] as? String, let user = c["user_id"] as? String else {
                throw QuotaFailure("用户 Token 凭据无效，请重新连接", retry: 0)
            }
            return try await newAPIUser(base: base, token: token, userID: user)
        case .oneApi:
            let subscription = try await get(base + "/dashboard/billing/subscription", key: secret)
            let usage = try await get(base + "/dashboard/billing/usage", key: secret)
            return try parseOneAPI(subscription, usage)
        case .sub2Api: return try parseSub2API(try await get(endpoint(base, "/v1/usage"), key: secret))
        case .general: return try parseGeneral(try await get(base + "/user/balance", key: secret))
        case .custom:
            guard let c = QJSON.parse(Data(secret.utf8)) as? [String: Any] else { throw QuotaFailure("查询脚本凭据无效，请重新连接", retry: 0) }
            return try await RelayScript.run(base: base, script: c["script"] as? String ?? "", apiKey: c["api_key"] as? String ?? "",
                                              accessToken: c["access_token"] as? String ?? "", userID: c["user_id"] as? String ?? "")
        }
    }

    /// 自动识别：只请求当前站点的已知额度接口，最多 5 次；接口不存在（404/405/非 JSON）就试下一个。
    static func detect(base: String, key: String) async throws -> (Kind, QuotaSnapshot) {
        var requests = 0
        func probe(_ path: String) async throws -> Any? {
            requests += 1
            guard requests <= 5 else { throw QuotaFailure("已达到自动识别请求上限", retry: 60) }
            let response = try await QuotaHTTP.send("GET", endpoint(base, path), headers: ["Authorization": "Bearer \(key)"], timeout: 5, service: "额度站点")
            if [404, 405].contains(response.status) { return nil }
            guard response.ok else { throw relayFailure(response) }
            guard let json = response.json else { return nil }
            if let v = json as? [String: Any], QJSON.bool(v["code"]) == false || QJSON.bool(v["success"]) == false || QJSON.bool(v["isValid"]) == false || (v["error"] != nil && !(v["error"] is NSNull)) {
                throw QuotaFailure("站点拒绝额度查询，请核对 API Key 与查询权限", retry: 60)
            }
            return json
        }
        // 优先专用额度协议；兼容计费接口放最后（它证明不了站点品牌，也证明不了额度属于账户还是 Key）。
        if let v = try await probe("/user/balance") as? [String: Any], v["balance"] != nil { return (.general, try parseGeneral(v)) }
        if let v = try await probe("/api/usage/token/") as? [String: Any],
           (QJSON.path(v, "data", "object") as? String) == "token_usage" || (v["object"] as? String) == "token_usage" {
            return (.newApi, try parseNewAPI(v))
        }
        if let v = try await probe("/v1/usage") as? [String: Any], v["mode"] != nil || v["remaining"] != nil || v["quota"] != nil {
            return (.sub2Api, try parseSub2API(v))
        }
        if let v = try await probe("/dashboard/billing/subscription") as? [String: Any], (v["object"] as? String) == "billing_subscription" {
            guard let usage = try await probe("/dashboard/billing/usage") else {
                throw QuotaFailure("计费额度明细不完整，请核对站点版本或手动选择类型", retry: 60)
            }
            return (.oneApi, try parseOneAPI(v, usage))
        }
        throw QuotaFailure("暂时无法自动识别额度接口，请核对站点地址或手动选择类型", retry: 60)
    }

    private static func required(_ v: [String: Any], _ key: String) throws -> Double {
        guard let n = QJSON.number(v[key]) else { throw QuotaFailure("站点返回的额度字段缺失或无效") }
        return n
    }
    private static func nonNegative(_ v: [String: Any], _ key: String) throws -> Double {
        let n = try required(v, key)
        guard n >= 0 else { throw QuotaFailure("站点返回的额度字段无效") }
        return n
    }

    static func parseNewAPI(_ json: Any) throws -> QuotaSnapshot {
        guard let v = json as? [String: Any] else { throw QuotaFailure("站点未返回有效的令牌额度") }
        let direct = (v["object"] as? String) == "token_usage"
        if (!direct && QJSON.bool(v["code"]) != true) || QJSON.bool(v["code"]) == false || QJSON.bool(v["success"]) == false || (v["error"] != nil && !(v["error"] is NSNull)) {
            throw QuotaFailure("站点未返回有效的令牌额度")
        }
        guard let d = direct ? v : v["data"] as? [String: Any], (d["object"] as? String) == "token_usage" else {
            throw QuotaFailure("该站点版本不支持 New API 令牌额度接口")
        }
        if let unit = d["unit"], !(unit is NSNull), (unit as? String) != "quota" { throw QuotaFailure("站点额度单位与 New API 令牌协议不一致") }
        guard let unlimited = QJSON.bool(d["unlimited_quota"]) else { throw QuotaFailure("站点未返回令牌限额状态") }
        let used = try nonNegative(d, "total_used")
        var s = QuotaSnapshot(plan: "New API")
        if unlimited {
            s.note = "令牌额度：不限"
        } else {
            let remaining = try required(d, "total_available"), limit = try nonNegative(d, "total_granted")
            if limit > 0 { s.windows.append(QuotaWindow(label: "令牌额度", seconds: nil, remaining: min(max(remaining / limit, 0), 1) * 100, reset: nil)) }
            s.balances.append(QuotaBalance(label: "令牌剩余", value: remaining, unit: "站点配额", used: used, limit: limit))
        }
        if let u = d["user_quota"] as? [String: Any] {
            if let unit = u["unit"], !(unit is NSNull), (unit as? String) != "quota" { throw QuotaFailure("站点账户额度单位与令牌额度不一致") }
            s.balances.insert(QuotaBalance(label: "账户额度", value: try required(u, "total_available"), unit: "站点配额", used: try nonNegative(u, "total_used")), at: 0)
        }
        return s
    }

    /// New API 账户余额：需要「用户 Access Token + 用户 ID」，按站点公开配置换算显示单位。
    static func newAPIUser(base: String, token rawToken: String, userID rawID: String) async throws -> QuotaSnapshot {
        let token = try QuotaInput.key(rawToken, name: "用户 Access Token")
        guard let id = UInt64(rawID.trimmingCharacters(in: .whitespaces)), id > 0 else { throw QuotaFailure("请输入有效的数字用户 ID", retry: 0) }
        let response = try await QuotaHTTP.send("GET", base + "/api/user/self", headers: ["Authorization": "Bearer \(token)", "New-Api-User": String(id)], service: "额度站点")
        if response.status == 401 { throw QuotaFailure("用户认证失败（401），请核对 Access Token 和用户 ID；API Key 无法读取账户余额", retry: 0) }
        guard response.ok else { throw relayFailure(response) }
        guard let v = response.json as? [String: Any], QJSON.bool(v["success"]) == true, let d = v["data"] as? [String: Any] else {
            throw QuotaFailure("无法读取账户余额，请核对用户 Token、用户 ID 和查询权限")
        }
        if let actual = QJSON.number(d["id"]), UInt64(exactly: actual) != id { throw QuotaFailure("站点返回的用户 ID 与填写值不一致，请核对账号", retry: 0) }
        let remaining = try required(d, "quota"), used = try nonNegative(d, "used_quota")
        var factor = 1.0, unit = "站点配额", label = "账户额度"
        if let status = try? await QuotaHTTP.send("GET", base + "/api/status", timeout: 5, service: "额度站点"),
           let sv = status.json as? [String: Any], QJSON.bool(sv["success"]) == true, let s = sv["data"] as? [String: Any],
           let per = QJSON.number(s["quota_per_unit"]), per > 0 {
            let display = (s["quota_display_type"] as? String) ?? (QJSON.bool(s["display_in_currency"]).map { $0 ? "USD" : "TOKENS" })
            var rate: Double?, symbol: String?
            switch display {
            case "USD"?: rate = 1; symbol = "USD"
            case "CNY"?: rate = QJSON.number(s["usd_exchange_rate"]); symbol = "CNY"
            case "CUSTOM"?:
                rate = QJSON.number(s["custom_currency_exchange_rate"])
                symbol = QJSON.string(s["custom_currency_symbol"]).flatMap { $0.count <= 12 ? $0 : nil }
            default: break
            }
            if let rate, rate > 0, let symbol, (rate / per).isFinite {
                factor = rate / per; unit = symbol; label = "账户余额"
            }
        }
        return QuotaSnapshot(plan: "New API", balances: [QuotaBalance(label: label, value: remaining * factor, unit: unit, used: used * factor)])
    }

    static func parseOneAPI(_ subscription: Any, _ usage: Any) throws -> QuotaSnapshot {
        guard let sub = subscription as? [String: Any], let use = usage as? [String: Any],
              (sub["object"] as? String) == "billing_subscription", (use["object"] as? String) == "list" else {
            throw QuotaFailure("该站点未返回有效的 One API 计费额度")
        }
        let limit = try nonNegative(sub, "hard_limit_usd")
        // 这个接口即使不按金额显示也把用量乘了 100。
        let used = try nonNegative(use, "total_usage") / 100
        var s = QuotaSnapshot(plan: "兼容计费接口")
        // 100000000 是官方的「不限」哨兵值，但和真实限额无法区分：不编造余额或百分比。
        if limit == 100_000_000 {
            s.note = "余额暂不可查询（站点为不限额或未公开限额）"
        } else {
            let remaining = limit - used
            if limit > 0 { s.windows.append(QuotaWindow(label: "计费额度", seconds: nil, remaining: min(max(remaining / limit, 0), 1) * 100, reset: nil)) }
            s.balances.append(QuotaBalance(label: "计费额度剩余", value: remaining, unit: "站点单位", used: used, limit: limit))
        }
        return s
    }

    static func parseSub2API(_ json: Any) throws -> QuotaSnapshot {
        guard let v = json as? [String: Any] else { throw QuotaFailure("站点未返回有效的 Sub2API 额度") }
        if QJSON.bool(v["isValid"]) == false || (v["isValid"] != nil && !(v["isValid"] is NSNull) && QJSON.bool(v["isValid"]) == nil)
            || QJSON.bool(v["success"]) == false || (v["error"] != nil && !(v["error"] is NSNull)) {
            throw QuotaFailure("站点未返回有效的 Sub2API 额度")
        }
        var s = QuotaSnapshot(plan: "Sub2API")
        guard let mode = v["mode"] as? String else {
            // 简化响应：只有 remaining / quota。
            let unit = (v["unit"] as? String) ?? (QJSON.path(v, "quota", "unit") as? String) ?? "USD"
            if v["remaining"] == nil && v["quota"] == nil { throw QuotaFailure("站点未返回 Sub2API 额度字段") }
            let total = QJSON.number(QJSON.path(v, "quota", "limit")).flatMap { $0 > 0 ? $0 : nil }
            let used = total != nil ? QJSON.number(QJSON.path(v, "quota", "used")) : nil
            let remaining = QJSON.number(v["remaining"]).flatMap { $0 >= 0 ? $0 : nil } ?? total.flatMap { t in used.map { t - $0 } }
            guard let remaining else { throw QuotaFailure("站点未返回 Sub2API 额度字段") }
            if let total, total > 0 { s.windows.append(QuotaWindow(label: "API Key 额度", seconds: nil, remaining: min(max(remaining / total, 0), 1) * 100, reset: nil)) }
            s.balances.append(QuotaBalance(label: "API Key 额度", value: remaining, unit: unit, used: used, limit: total))
            return s
        }
        if let unit = v["unit"], !(unit is NSNull), (unit as? String) != "USD" { throw QuotaFailure("站点返回了未知的额度单位") }
        switch mode {
        case "quota_limited":
            if let q = v["quota"] as? [String: Any] {
                guard (q["unit"] as? String) == "USD" else { throw QuotaFailure("站点返回了未知的额度单位") }
                let limit = try nonNegative(q, "limit"), used = try nonNegative(q, "used"), remaining = try required(q, "remaining")
                s.balances.append(QuotaBalance(label: "API Key 总额度", value: remaining, unit: "USD", used: used, limit: limit))
                if limit > 0 { s.windows.append(QuotaWindow(label: "总额度", seconds: nil, remaining: min(max(remaining / limit, 0), 1) * 100, reset: nil)) }
            }
            if let rows = v["rate_limits"] as? [[String: Any]] {
                guard rows.count <= 3 else { throw QuotaFailure("站点返回了重复或过多的限额周期") }
                var seen = Set<Int>()
                for row in rows {
                    if let unit = row["unit"], !(unit is NSNull), (unit as? String) != "USD" { throw QuotaFailure("站点返回了未知的额度单位") }
                    let window: (String, Int)
                    switch row["window"] as? String {
                    case "5h"?: window = ("5 小时", 18000)
                    case "1d"?: window = ("每日", 86400)
                    case "7d"?: window = ("每周", 604_800)
                    default: throw QuotaFailure("站点返回了未知的限额周期")
                    }
                    guard seen.insert(window.1).inserted else { throw QuotaFailure("站点返回了重复的限额周期") }
                    let limit = try nonNegative(row, "limit"), used = try nonNegative(row, "used"), remaining = try required(row, "remaining")
                    // 这里的限额是美元花费上限，不是请求次数。
                    if limit > 0 {
                        s.windows.append(QuotaWindow(label: window.0, seconds: window.1, remaining: min(max(remaining / limit, 0), 1) * 100, reset: QJSON.date(row["reset_at"]),
                                                     amount: QuotaAmount(remaining: remaining, limit: limit)))
                    }
                    _ = used
                }
            }
            if let remaining = QJSON.number(v["remaining"]), remaining >= 0 {
                s.balances.insert(QuotaBalance(label: "API Key 剩余额度", value: remaining, unit: "USD"), at: 0)
            }
        case "unrestricted":
            guard (v["unit"] as? String) == "USD" else { throw QuotaFailure("站点返回了未知的额度单位") }
            if let sub = v["subscription"] as? [String: Any] {
                for (prefix, label, seconds) in [("daily", "每日", 86400), ("weekly", "每周", 604_800), ("monthly", "每月", 2_592_000)] {
                    let field = "\(prefix)_limit_usd"
                    // 字段缺失不代表用完，也不代表不限。
                    if sub[field] == nil || sub[field] is NSNull { continue }
                    let limit = try nonNegative(sub, field)
                    if limit == 0 { continue }
                    let used = try nonNegative(sub, "\(prefix)_usage_usd")
                    let remaining = max(limit - used, 0)
                    s.windows.append(QuotaWindow(label: label, seconds: seconds, remaining: min(max(remaining / limit, 0), 1) * 100, reset: nil,
                                                 amount: QuotaAmount(remaining: remaining, limit: limit)))
                }
                if s.windows.isEmpty {
                    // 只有订阅模式下的 -1 才明确表示不限额。
                    guard QJSON.number(v["remaining"]) == -1 else { throw QuotaFailure("站点未返回可用的订阅限额明细") }
                    s.note = "订阅额度：不限"
                }
            } else if v["balance"] != nil && !(v["balance"] is NSNull) {
                s.balances.append(QuotaBalance(label: "账户余额", value: try required(v, "balance"), unit: "USD"))
            } else {
                throw QuotaFailure("站点未返回订阅限额或钱包余额，请检查站点版本与权限")
            }
        default:
            throw QuotaFailure("该站点版本不支持当前 Sub2API 额度协议")
        }
        guard !s.isEmpty else { throw QuotaFailure("站点未返回可用的额度明细") }
        return s
    }

    static func parseGeneral(_ json: Any) throws -> QuotaSnapshot {
        guard let v = json as? [String: Any] else { throw QuotaFailure("站点未返回可用余额") }
        if QJSON.bool(v["is_active"]) == false || QJSON.bool(v["success"]) == false || QJSON.bool(v["isValid"]) == false || (v["error"] != nil && !(v["error"] is NSNull)) {
            throw QuotaFailure("站点未返回可用余额，请核对账号与权限")
        }
        let unit = (v["unit"] as? String) ?? "USD"
        guard !unit.isEmpty, unit.count <= 16 else { throw QuotaFailure("查询结果的单位无效") }
        return QuotaSnapshot(plan: "通用余额", balances: [QuotaBalance(label: "账户余额", value: try required(v, "balance"), unit: unit)])
    }
}

/// 兼容 CC Switch 的 request / extractor 查询脚本（对应上游 relay_script.rs）。
/// 用系统自带的 JavaScriptCore 执行：单次 5 秒超时；只能请求所填站点的同源接口。
enum RelayScript {
    static let defaultScript = """
    ({
      request: {
        url: "{{baseUrl}}/user/balance",
        method: "GET",
        headers: { "Authorization": "Bearer {{apiKey}}" }
      },
      extractor: function(response) {
        return { remaining: response.balance, unit: "USD" };
      }
    })
    """

    static func evaluate(_ code: String, response: Any?) throws -> Any {
        let created: JSContext? = JSContext()
        guard let context = created else { throw QuotaFailure("无法启动查询脚本", retry: 0) }
        var exception: String?
        context.exceptionHandler = { _, value in exception = value?.toString() }
        // 超时由调用方的整体超时兜底；脚本本身不应该有循环等待。
        guard let config = context.evaluateScript(code), exception == nil, config.isObject else {
            throw QuotaFailure("查询脚本执行失败：\(exception ?? "没有返回对象")", retry: 0)
        }
        let target: JSValue?
        if let response {
            guard let extractor = config.objectForKeyedSubscript("extractor"), extractor.isObject else { throw QuotaFailure("查询脚本缺少 extractor 函数", retry: 0) }
            let jsonText = QJSON.string(fromJSON: response)
            let parsed = context.objectForKeyedSubscript("JSON")?.invokeMethod("parse", withArguments: [jsonText])
            target = extractor.call(withArguments: parsed.map { [$0] } ?? [])
        } else {
            target = config.objectForKeyedSubscript("request")
        }
        guard exception == nil, let target else { throw QuotaFailure("查询脚本执行失败：\(exception ?? "未知错误")", retry: 0) }
        guard let text = context.objectForKeyedSubscript("JSON")?.invokeMethod("stringify", withArguments: [target]).toString(),
              let value = QJSON.parse(Data(text.utf8)) else { throw QuotaFailure("查询脚本未返回有效 JSON", retry: 0) }
        return value
    }

    static func run(base rawBase: String, script: String, apiKey: String, accessToken: String, userID: String) async throws -> QuotaSnapshot {
        let base = try QuotaInput.site(rawBase, allowLoopbackHTTP: true)
        guard !script.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, script.utf8.count <= 65536 else {
            throw QuotaFailure("请输入 64 KB 以内的查询脚本", retry: 0)
        }
        var code = script
        for (key, value) in [("baseUrl", base), ("apiKey", apiKey), ("accessToken", accessToken), ("userId", userID)] {
            code = code.replacingOccurrences(of: "{{\(key)}}", with: value)
        }
        guard let config = try evaluate(code, response: nil) as? [String: Any] else { throw QuotaFailure("查询脚本缺少 request 配置", retry: 0) }
        guard let urlText = config["url"] as? String, let url = URL(string: urlText), let origin = URL(string: base) else {
            throw QuotaFailure("查询脚本的请求地址无效", retry: 0)
        }
        guard url.scheme == origin.scheme, url.host == origin.host, url.port == origin.port, url.user == nil, url.password == nil, url.fragment == nil else {
            throw QuotaFailure("查询脚本必须请求所填站点的同源接口", retry: 0)
        }
        let method = (config["method"] as? String) ?? "GET"
        guard ["GET", "POST"].contains(method) else { throw QuotaFailure("额度查询脚本仅支持 GET 或 POST", retry: 0) }
        var headers: [String: String] = [:]
        if let raw = config["headers"], !(raw is NSNull) {
            guard let dict = raw as? [String: Any] else { throw QuotaFailure("查询脚本的 headers 应为对象", retry: 0) }
            let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "!#$%&'*+-.^_`|~"))
            for (name, value) in dict {
                guard let text = value as? String, !name.isEmpty, name.unicodeScalars.allSatisfy({ $0.isASCII && allowed.contains($0) }),
                      !text.unicodeScalars.contains(where: { $0.value < 32 }),
                      !["host", "content-length", "transfer-encoding", "connection"].contains(name.lowercased()) else {
                    throw QuotaFailure("查询脚本含无效请求头", retry: 0)
                }
                headers[name] = text
            }
        }
        var body: Data?
        if method == "POST" {
            guard let text = config["body"] as? String else { throw QuotaFailure("POST 查询脚本需提供字符串 body", retry: 0) }
            body = Data(text.utf8)
        }
        let response = try await QuotaHTTP.send(method, url.absoluteString, headers: headers, body: body, service: "额度站点")
        guard response.ok else { throw RelayQuota.relayFailure(response) }
        guard let json = response.json else { throw QuotaFailure("站点未返回有效的 JSON 额度响应", retry: 30) }
        return try parseResult(try evaluate(code, response: json))
    }

    /// 脚本结果：一个对象或对象数组，字段 remaining / total / used / unit / planName / isValid。
    static func parseResult(_ value: Any) throws -> QuotaSnapshot {
        let rows: [Any]
        if let list = value as? [Any] {
            guard !list.isEmpty, list.count <= 32 else { throw QuotaFailure("查询脚本返回的额度列表为空或过多") }
            rows = list
        } else {
            rows = [value]
        }
        var s = QuotaSnapshot(plan: "自定义查询")
        for item in rows {
            guard let row = item as? [String: Any] else { throw QuotaFailure("查询脚本应返回对象或对象数组") }
            if let valid = row["isValid"], !(valid is NSNull), (valid as? Bool) != true { throw QuotaFailure("查询脚本返回的账号状态无效，请检查凭据与接口") }
            for name in ["remaining", "total", "used"] where row[name] != nil && !(row[name] is NSNull) && QJSON.number(row[name]) == nil {
                throw QuotaFailure("查询脚本返回的额度字段无效")
            }
            let unit = (row["unit"] as? String) ?? "站点单位"
            guard !unit.isEmpty, unit.count <= 16 else { throw QuotaFailure("查询结果的单位无效") }
            let label = QJSON.string(row["planName"]) ?? "剩余额度"
            guard label.count <= 128 else { throw QuotaFailure("查询脚本返回的套餐名称无效") }
            let total = QJSON.number(row["total"]), used = QJSON.number(row["used"])
            let remaining = QJSON.number(row["remaining"]) ?? total.flatMap { t in used.map { t - $0 } }
            if let total, let remaining, total > 0 {
                s.windows.append(QuotaWindow(label: label, seconds: nil, remaining: min(max(remaining / total, 0), 1) * 100, reset: nil,
                                             amount: QuotaAmount(remaining: remaining, limit: total)))
            }
            if let remaining { s.balances.append(QuotaBalance(label: label, value: remaining, unit: unit, used: used, limit: total)) }
        }
        guard !s.isEmpty else { throw QuotaFailure("查询脚本没有返回可显示的额度") }
        return s
    }
}
