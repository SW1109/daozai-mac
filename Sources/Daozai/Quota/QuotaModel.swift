import CryptoKit
import Foundation

// AI 额度的数据结构。字段含义沿用岛仔 src/quota.rs：
// Window = 一个周期额度（剩余百分比 + 可选的具体点数）；Balance = 余额类（钱包、积分、中转站配额）。

/// 岛仔支持的 19 个额度来源。
enum QuotaProvider: String, CaseIterable, Identifiable, Codable {
    case codex, claude, kimi, grokBot, gemini, zcode, workBuddy, deepSeek, openCodeGo, miniMax, glm
    case newApi, oneApi, sub2Api, kiro, doubao, relayGeneral, relayCustom, antigravity

    var id: String { rawValue }

    var name: String {
        switch self {
        case .codex: return "Codex"
        case .claude: return "Claude"
        case .kimi: return "Kimi"
        case .grokBot: return "Grok Bot"
        case .gemini: return "Gemini"
        case .zcode: return "ZCode"
        case .workBuddy: return "WorkBuddy"
        case .deepSeek: return "DeepSeek"
        case .openCodeGo: return "OpenCode Go"
        case .miniMax: return "MiniMax"
        case .glm: return "GLM"
        case .newApi: return "New API"
        case .oneApi: return "One API"
        case .sub2Api: return "Sub2API"
        case .kiro: return "Kiro"
        case .doubao: return "豆包"
        case .relayGeneral: return "通用余额"
        case .relayCustom: return "自定义查询"
        case .antigravity: return "Antigravity"
        }
    }

    /// 设置里「添加」时如何连接。
    enum Connection: Equatable {
        /// 读取官方客户端的本机登录文件（只读）。
        case loginFile
        /// Claude：读取 Claude Code 状态栏导出的用量，或 Claude 桌面版的本地用量记录。
        case claudeLocal
        /// 套餐 / API Key；`regions` 非空时要手选地区，Key 不会跨区重试。
        case apiKey(regions: Bool)
        /// 中转站：站点地址 + 凭据。
        case relay
        /// 从浏览器复制 Cookie 请求头。
        case cookie(needsEmail: Bool)
        /// 在默认浏览器里登录，岛仔轮询授权结果。
        case browser
        /// 调用已登录的官方命令行工具。
        case cli
        /// 已停用：只保留旧账号。
        case retired
    }

    var connection: Connection {
        switch self {
        case .codex, .kimi, .kiro: return .loginFile
        case .claude: return .claudeLocal
        case .deepSeek, .openCodeGo: return .apiKey(regions: false)
        case .miniMax, .glm: return .apiKey(regions: true)
        case .newApi, .oneApi, .sub2Api, .relayGeneral, .relayCustom: return .relay
        case .gemini: return .cookie(needsEmail: true)
        case .doubao: return .cookie(needsEmail: false)
        case .grokBot, .workBuddy: return .browser
        case .antigravity: return .cli
        case .zcode: return .retired
        }
    }

    /// 设置页「添加」菜单里的顺序与分组；中转站的五种协议合并成一个入口。
    static let addable: [QuotaProvider] = [
        .codex, .claude, .kimi, .kiro, .gemini, .antigravity, .grokBot, .workBuddy, .doubao,
        .deepSeek, .glm, .miniMax, .openCodeGo, .newApi,
    ]

    var hint: String {
        switch self {
        case .codex: return "读取 Codex CLI 的本机登录（~/.codex/auth.json），只读，不续期、不改写。显示 5 小时与每周额度。"
        case .kimi: return "读取 Kimi Code 的本机登录（~/.kimi/credentials/kimi-code.json）。登录过期时请在 Kimi Code 里重新登录，岛仔下次刷新时会自动读取新登录。"
        case .kiro: return "读取 Kiro 的本机登录缓存（~/.aws/sso/cache/kiro-auth-token.json），只读。首次查询后绑定服务端返回的用户身份，切换账号时会提示重新连接。"
        case .claude: return "Claude 不读取登录令牌：Claude Code 通过状态栏把用量写到本机文件（岛仔可以帮你配置）；Claude 桌面版读取它自己的本地用量记录。"
        case .gemini: return "在浏览器打开 gemini.google.com/usage 并登录，按 ⌥⌘I 打开开发者工具 → 网络，刷新页面后任选一个请求，复制请求头里的整段 Cookie。Cookie 只保存在本机钥匙串。"
        case .doubao: return "在浏览器打开 www.doubao.com/member/quota-management 并登录，按 ⌥⌘I 打开开发者工具 → 网络，刷新后任选一个请求，复制请求头里的整段 Cookie（需包含 sessionid）。只保存在本机钥匙串。"
        case .grokBot: return "点「在浏览器登录」会打开登录页，登录完成后岛仔自动拿到授权（最长等 5 分钟）。授权保存在本机钥匙串，过期前自动续期。"
        case .workBuddy: return "点「在浏览器登录」会打开 WorkBuddy 官网，登录个人账号后岛仔自动拿到授权（最长等 10 分钟）。只支持个人账号。"
        case .antigravity: return "调用已登录的 Antigravity CLI（agy）执行只读的 /usage 和 /credits 报告，不发送对话。请先安装并在 CLI 中登录。"
        case .deepSeek: return "填写 DeepSeek 开放平台的 API Key，显示账户余额。"
        case .glm: return "填写智谱 GLM Coding Plan 的套餐 Key，并选择 Key 所属地区（中国区 open.bigmodel.cn / 国际区 api.z.ai）。ZCode 用户也用这里连接。"
        case .miniMax: return "填写 MiniMax 编程套餐的 API Key，并选择 Key 所属地区（中国区 / 国际区）。"
        case .openCodeGo: return "填写 OpenCode Go 套餐的 API Key，显示滚动、每周、每月使用率。"
        case .newApi, .oneApi, .sub2Api, .relayGeneral, .relayCustom:
            return "填写中转站的站点根地址（HTTPS）和 API Key。默认自动识别 New API、Sub2API、通用余额与兼容计费接口；也可以手动指定，或用自定义查询脚本（兼容 CC Switch）。Key 只发给你填写的站点。"
        case .zcode: return "ZCode 本机连接已停用，请用 GLM Coding Plan 的套餐 Key 重新连接。"
        }
    }

    var setupLink: (title: String, url: String)? {
        switch self {
        case .deepSeek: return ("打开 DeepSeek 开放平台", "https://platform.deepseek.com/api_keys")
        case .glm: return ("打开智谱开放平台", "https://open.bigmodel.cn/usercenter/apikeys")
        case .miniMax: return ("打开 MiniMax 开放平台", "https://platform.minimaxi.com/")
        case .openCodeGo: return ("打开 OpenCode", "https://opencode.ai/")
        case .gemini: return ("打开 Gemini 用量页", "https://gemini.google.com/usage")
        case .doubao: return ("打开豆包额度页", "https://www.doubao.com/member/quota-management")
        case .antigravity: return ("安装 Antigravity CLI", "https://antigravity.google/docs/getting-started?tab=cli")
        default: return nil
        }
    }

    /// 品牌色（额度圆环）。
    var tint: (Double, Double, Double) {
        switch self {
        case .codex: return (0.36, 0.78, 0.62)
        case .claude: return (0.85, 0.47, 0.34)
        case .kimi: return (0.30, 0.55, 1.0)
        case .grokBot: return (0.85, 0.85, 0.90)
        case .gemini, .antigravity: return (0.38, 0.55, 0.98)
        case .workBuddy: return (0.45, 0.40, 0.98)
        case .deepSeek: return (0.33, 0.45, 0.95)
        case .glm, .zcode: return (0.30, 0.42, 0.98)
        case .miniMax: return (0.95, 0.35, 0.45)
        case .openCodeGo: return (0.95, 0.65, 0.25)
        case .kiro: return (0.60, 0.40, 0.98)
        case .doubao: return (0.25, 0.60, 1.0)
        case .newApi, .oneApi, .sub2Api, .relayGeneral, .relayCustom: return (0.30, 0.80, 0.80)
        }
    }
}

struct QuotaAmount: Codable, Equatable {
    var remaining: Double
    var limit: Double

    init(remaining: Double, limit: Double) {
        let limit = max(0, limit)
        self.limit = limit
        self.remaining = min(max(remaining, 0), limit)
    }

    var full: String { "\(QuotaFormat.number(remaining)) / \(QuotaFormat.number(limit))" }
}

struct QuotaWindow: Codable, Equatable, Identifiable {
    var label: String
    /// 周期长度（秒）；未知时为空。
    var seconds: Int?
    /// 剩余百分比 0–100。
    var remaining: Double
    var reset: Date?
    /// 积分型额度的具体数值（例如 Kiro 点数）。
    var amount: QuotaAmount?

    var id: String { "\(label)|\(seconds ?? -1)" }

    var valueText: String {
        if let amount { return amount.full }
        if remaining > 0 && remaining < 1 { return "<1%" }
        return "\(Int(remaining.rounded()))%"
    }
}

/// 余额类读数：钱包余额、积分、中转站配额。`limit` 有值时同时能画进度。
struct QuotaBalance: Codable, Equatable, Identifiable {
    var label: String
    var value: Double
    var unit: String
    var used: Double?
    var limit: Double?

    var id: String { label }

    var text: String {
        switch unit {
        case "CNY": return "¥" + QuotaFormat.money(value)
        case "USD": return "$" + QuotaFormat.money(value)
        case "": return QuotaFormat.number(value)
        default: return "\(QuotaFormat.number(value)) \(unit)"
        }
    }
}

struct QuotaSnapshot: Codable, Equatable {
    var plan: String = ""
    /// 主要的周期额度（最多画两个圆环）。
    var windows: [QuotaWindow] = []
    /// 其余周期额度，只在明细里显示。
    var extra: [QuotaWindow] = []
    var balances: [QuotaBalance] = []
    /// 补充说明（例如「Workspace 暂无可读取额度」）。
    var note: String?
    var at: Date = Date()

    var isEmpty: Bool { windows.isEmpty && extra.isEmpty && balances.isEmpty && note == nil }

    /// 圆环：按周期从短到长取前两个。
    var rings: [QuotaWindow] {
        Array(windows.sorted { ($0.seconds ?? Int.max) < ($1.seconds ?? Int.max) }.prefix(2))
    }

    /// 最紧张的剩余百分比（用于低额度提醒和颜色）。
    var lowest: Double? {
        (windows.map { $0.remaining } + balances.compactMap { b in b.limit.flatMap { $0 > 0 ? b.value / $0 * 100 : nil } }).min()
    }

    /// 一行摘要：「5 小时 62% · 本周 80%」「¥12.34」。
    var summary: String {
        if !windows.isEmpty {
            return rings.map { "\($0.label) \($0.valueText)" }.joined(separator: " · ")
        }
        if let first = balances.first { return first.text }
        return note ?? "暂无数据"
    }
}

struct QuotaFailure: Error, Equatable {
    var message: String
    /// 多少秒后再自动重试；0 表示需要用户处理（重新登录、换 Key），不自动重试。
    var retryAfter: Int
    var rateLimited: Bool

    init(_ message: String, retry: Int = 60, rateLimited: Bool = false) {
        self.message = message
        retryAfter = retry
        self.rateLimited = rateLimited
    }
}

/// 账号可选的自定义配色，未设置时沿用服务商默认品牌色。
enum QuotaColor: String, CaseIterable, Codable, Identifiable {
    case emerald, sky, amber, violet, rose, teal, silver

    var id: String { rawValue }

    var label: String {
        switch self {
        case .emerald: return "翡翠绿"
        case .sky: return "晴空蓝"
        case .amber: return "琥珀橙"
        case .violet: return "紫罗兰"
        case .rose: return "玫瑰红"
        case .teal: return "青碧色"
        case .silver: return "银灰"
        }
    }

    var rgb: (Double, Double, Double) {
        switch self {
        case .emerald: return (0.30, 0.82, 0.56)
        case .sky: return (0.30, 0.62, 1.0)
        case .amber: return (0.98, 0.68, 0.25)
        case .violet: return (0.64, 0.45, 0.98)
        case .rose: return (0.95, 0.36, 0.50)
        case .teal: return (0.28, 0.82, 0.82)
        case .silver: return (0.76, 0.78, 0.84)
        }
    }
}

/// 一个已连接的额度账号。凭据不在这里：`credential` 只是钥匙串里的引用名。
struct QuotaAccount: Codable, Identifiable, Equatable {
    var id: String
    var provider: QuotaProvider
    var alias: String
    /// 登录文件路径、CLI 路径、站点地址或地区（cn / global），按来源不同含义不同。
    var source: String = ""
    var credential: String?
    /// 中转站协议（RelayQuota.Kind 的原始值）。
    var kind: String?
    /// 服务端返回的账号标识（哈希），用来发现「登录文件换了账号」。
    var owner: String?
    var enabled: Bool = true
    var pinned: Bool = false
    /// 自定义圆环与标识配色（可选，向后兼容旧配置）。
    var customColor: QuotaColor? = nil

    var displayTint: (Double, Double, Double) {
        customColor?.rgb ?? provider.tint
    }

    static func newID(_ provider: QuotaProvider) -> String {
        "\(provider.rawValue)-\(UUID().uuidString.prefix(8).lowercased())"
    }
}

enum QuotaFormat {
    static func number(_ value: Double) -> String {
        let digits = value < 1 ? 2 : 1
        let factor = pow(10, Double(digits))
        let rounded = (value * factor).rounded() / factor
        if rounded >= 1000 || rounded.rounded() == rounded { return String(format: "%.0f", rounded) }
        return String(format: "%.\(digits)f", rounded)
    }

    /// 两位小数并带千位分隔符：1,234.50。
    static func money(_ value: Double) -> String {
        let formatter = NumberFormatter()
        formatter.numberStyle = .decimal
        formatter.minimumFractionDigits = 2
        formatter.maximumFractionDigits = 2
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.groupingSeparator = ","
        formatter.usesGroupingSeparator = true
        return formatter.string(from: NSNumber(value: value)) ?? String(format: "%.2f", value)
    }

    /// 周期名称，对应上游 `cadence`。
    static func cadence(_ seconds: Int?) -> String {
        guard let s = seconds, s > 0 else { return "额度周期" }
        switch s {
        case 18000: return "5 小时"
        case 604_800: return "本周"
        case 86400: return "今日"
        default:
            if s % 86400 == 0 { return "\(s / 86400) 天" }
            if s % 3600 == 0 { return "\(s / 3600) 小时" }
            return "\(s / 60) 分钟"
        }
    }

    static func reset(_ date: Date?, now: Date = Date()) -> String? {
        guard let date else { return nil }
        let seconds = date.timeIntervalSince(now)
        if seconds <= 0 { return "即将重置" }
        if seconds < 3600 { return "\(max(1, Int(seconds / 60))) 分钟后重置" }
        if seconds < 86400 { return String(format: "%.0f 小时后重置", (seconds / 3600).rounded(.up)) }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateFormat = "M月d日 HH:mm 重置"
        return formatter.string(from: date)
    }
}

/// JSON 读取小工具：上游大量使用「数字或数字字符串」「秒或毫秒时间戳或 RFC 3339」。
enum QJSON {
    static func number(_ value: Any?) -> Double? {
        if let n = value as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID() {
            let d = n.doubleValue
            return d.isFinite ? d : nil
        }
        if let s = value as? String, let d = Double(s.trimmingCharacters(in: .whitespaces)), d.isFinite { return d }
        return nil
    }

    /// 只认 JSON 的 true / false（数字 0、1 不算）。
    static func bool(_ value: Any?) -> Bool? {
        guard let n = value as? NSNumber, CFGetTypeID(n) == CFBooleanGetTypeID() else { return nil }
        return n.boolValue
    }

    static func int(_ value: Any?) -> Int? {
        number(value).flatMap { $0.rounded() == $0 ? Int(exactly: $0) : nil }
    }

    static func string(_ value: Any?) -> String? {
        guard let s = value as? String else { return nil }
        let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
        return t.isEmpty ? nil : t
    }

    static func dict(_ value: Any?) -> [String: Any]? { value as? [String: Any] }
    static func array(_ value: Any?) -> [Any]? { value as? [Any] }

    static func path(_ root: Any?, _ keys: String...) -> Any? {
        var current = root
        for key in keys {
            current = (current as? [String: Any])?[key]
        }
        return current
    }

    private static let iso: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()
    private static let isoPlain = ISO8601DateFormatter()

    static func rfc3339(_ value: Any?) -> Date? {
        guard let s = value as? String else { return nil }
        return iso.date(from: s) ?? isoPlain.date(from: s)
    }

    /// 秒、毫秒或 RFC 3339。
    static func date(_ value: Any?) -> Date? {
        if let d = rfc3339(value) { return d.timeIntervalSince1970 > 0 ? d : nil }
        guard let n = number(value), n > 0 else { return nil }
        let seconds = n >= 1_000_000_000_000 ? n / 1000 : n
        guard seconds <= 4_102_444_800 else { return nil }
        return Date(timeIntervalSince1970: seconds)
    }

    static func parse(_ data: Data) -> Any? {
        var bytes = data
        if bytes.starts(with: [0xEF, 0xBB, 0xBF]) { bytes = bytes.dropFirst(3) }
        return try? JSONSerialization.jsonObject(with: bytes, options: [.fragmentsAllowed])
    }

    static func read(_ path: String) -> Any? {
        guard let data = FileManager.default.contents(atPath: (path as NSString).expandingTildeInPath) else { return nil }
        return parse(data)
    }

    /// JWT 的载荷部分（不校验签名，只用来读账号标识和过期时间）。
    static func jwtClaims(_ token: String) -> [String: Any]? {
        let parts = token.split(separator: ".")
        guard parts.count >= 2 else { return nil }
        var base = String(parts[1]).replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        while base.count % 4 != 0 { base += "=" }
        guard let data = Data(base64Encoded: base) else { return nil }
        return parse(data) as? [String: Any]
    }

    static func string(fromJSON object: Any) -> String {
        guard let data = try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys]) else { return "{}" }
        return String(decoding: data, as: UTF8.self)
    }
}

enum Hash {
    static func sha256(_ text: String) -> String {
        SHA256.hash(data: Data(text.utf8)).map { String(format: "%02x", $0) }.joined()
    }
}
