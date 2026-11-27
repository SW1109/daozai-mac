import Foundation
import Security

/// 邮箱类型与服务器预设，沿用岛仔 mail.rs 的 `Provider`。
enum MailProvider: String, CaseIterable, Identifiable, Codable {
    case qq, mail163 = "163", mail126 = "126", exmail, icloud, gmail, microsoft, custom

    var id: String { rawValue }

    var label: String {
        switch self {
        case .qq: return "QQ 邮箱"
        case .mail163: return "163 邮箱"
        case .mail126: return "126 邮箱"
        case .exmail: return "腾讯企业邮"
        case .icloud: return "iCloud 邮箱"
        case .gmail: return "Gmail"
        case .microsoft: return "Outlook / Hotmail（暂不支持）"
        case .custom: return "自定义 IMAP"
        }
    }

    var host: String {
        switch self {
        case .qq: return "imap.qq.com"
        case .mail163: return "imap.163.com"
        case .mail126: return "imap.126.com"
        case .exmail: return "imap.exmail.qq.com"
        case .icloud: return "imap.mail.me.com"
        case .gmail: return "imap.gmail.com"
        case .microsoft: return "outlook.office365.com"
        case .custom: return ""
        }
    }

    /// 163 / 126 在 LOGIN 之前必须发 ID。
    var needsID: Bool { self == .mail163 || self == .mail126 }

    var supported: Bool { self != .microsoft }

    /// 设置界面的操作指引（原文来自岛仔）。
    var hint: String {
        switch self {
        case .microsoft:
            return "Outlook、Hotmail、Live 和 Microsoft 365 云邮箱需要 OAuth 授权，岛仔暂不支持密码直连。"
        case .custom:
            return "向学校或单位管理员确认 IMAP 主机、TLS 端口及用户名。仅支持连接即加密的 IMAP over TLS（通常 993）与 LOGIN / 应用专用密码。严格校验证书；不支持明文、STARTTLS、OAuth2 或网页登录 / SSO。"
        case .qq:
            return "1. 登录 QQ 邮箱网页版，点右上角「设置」→ 左侧「账号与安全」。\n2. 在新页面选「安全设置」，找到「POP3/IMAP/SMTP/Exchange/CardDAV 服务」；未开启时先按提示开启。\n3. 点「生成授权码」，完成验证后复制到下方。这里填授权码，不是 QQ 密码或邮箱独立密码。"
        case .mail163, .mail126:
            return "1. 登录对应的网易邮箱网页版，点顶部「设置」→「POP3/SMTP/IMAP」。\n2. 确认「IMAP/SMTP 服务」已开启；首次开启时按提示完成验证。\n3. 在「授权密码管理」中点「新增授权密码」，完成验证后复制到下方。填客户端授权码，不是邮箱登录密码。"
        case .exmail:
            return "1. 登录腾讯企业邮网页版，在「设置」→「收发信设置」检查 IMAP/SMTP 服务。\n2. 常见网页版在「设置」→「邮箱绑定」→「客户端专用密码」→「生成新密码」获取密码；启用安全登录后须使用专用密码。\n3. 找不到入口或服务被禁用时，请让企业管理员确认客户端接入方式。"
        case .icloud:
            return "1. 登录 Apple 账户页面，进入「登录和安全」→「App 专用密码」。\n2. 选择「生成 App 专用密码」，按提示完成验证；账户需已开启双重认证。\n3. 邮箱栏填完整的 iCloud 邮箱地址，下方填刚生成的 App 专用密码，不是 Apple 账户密码。"
        case .gmail:
            return "1. 登录 Google 账户，开启两步验证。\n2. 打开下方「应用专用密码」页面，输入应用名称（例如：岛仔）并创建，复制生成的 16 位密码。\n3. 邮箱栏填完整 Gmail 地址，下方填应用专用密码，不是 Google 登录密码。"
        }
    }

    var setupLink: (title: String, url: String)? {
        switch self {
        case .qq: return ("打开 QQ 邮箱网页版", "https://mail.qq.com/")
        case .mail163: return ("打开 163 邮箱网页版", "https://mail.163.com/")
        case .mail126: return ("打开 126 邮箱网页版", "https://mail.126.com/")
        case .exmail: return ("打开腾讯企业邮网页版", "https://exmail.qq.com/")
        case .icloud: return ("打开 Apple 账户", "https://account.apple.com/")
        case .gmail: return ("打开应用专用密码", "https://myaccount.google.com/apppasswords")
        case .microsoft: return ("打开 Outlook 网页版", "https://outlook.live.com/mail/")
        case .custom: return nil
        }
    }

    /// 按邮箱后缀猜类型，减少手动选择。
    static func guess(email: String) -> MailProvider? {
        let domain = email.split(separator: "@").last.map { $0.lowercased() } ?? ""
        switch domain {
        case "qq.com", "foxmail.com", "vip.qq.com": return .qq
        case "163.com", "vip.163.com": return .mail163
        case "126.com": return .mail126
        case "icloud.com", "me.com", "mac.com": return .icloud
        case "gmail.com", "googlemail.com": return .gmail
        case "outlook.com", "hotmail.com", "live.com", "msn.com": return .microsoft
        default: return nil
        }
    }
}

/// 一个邮箱账号。只存配置，授权码放在钥匙串里。
struct MailAccount: Codable, Identifiable, Equatable {
    var email: String
    var provider: MailProvider
    var host: String
    var port: UInt16
    var username: String
    var enabled: Bool = true

    var id: String { "\(username.lowercased())@\(host.lowercased()):\(port)" }

    init(email: String, provider: MailProvider, host: String? = nil, port: UInt16 = 993, username: String? = nil) {
        let trimmed = email.trimmingCharacters(in: .whitespacesAndNewlines)
        self.email = trimmed
        self.provider = provider
        let customHost = host?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        self.host = provider == .custom ? customHost : provider.host
        self.port = provider == .custom ? port : 993
        let customUser = username?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        self.username = provider == .custom && !customUser.isEmpty ? customUser : trimmed
    }

    func validate() -> String? {
        if !provider.supported { return provider.hint }
        if !email.contains("@") || email.hasPrefix("@") || email.hasSuffix("@") { return "请填写完整的邮箱地址" }
        if host.isEmpty { return "请填写 IMAP 服务器地址" }
        if host.contains("/") || host.contains(" ") { return "服务器地址只填主机名，例如 imap.example.com" }
        if port == 0 { return "端口无效" }
        return nil
    }
}

enum MailAccountStore {
    private static let key = "mailAccounts"

    static func load() -> [MailAccount] {
        guard let data = UserDefaults.standard.data(forKey: key) else { return [] }
        return (try? JSONDecoder().decode([MailAccount].self, from: data)) ?? []
    }

    static func save(_ accounts: [MailAccount]) {
        if let data = try? JSONEncoder().encode(accounts) {
            UserDefaults.standard.set(data, forKey: key)
        }
    }
}

/// 授权码存在登录钥匙串里，键是「用户名@服务器:端口」。
enum Keychain {
    private static let service = "io.github.daozai.mac.mail"

    static func save(_ secret: String, for account: String) -> String? {
        let base: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
        SecItemDelete(base as CFDictionary)
        var item = base
        item[kSecValueData as String] = Data(secret.utf8)
        item[kSecAttrLabel as String] = "岛仔邮箱授权码（\(account)）"
        item[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        let status = SecItemAdd(item as CFDictionary, nil)
        return status == errSecSuccess ? nil : "保存授权码失败（钥匙串错误 \(status)）"
    }

    static func load(_ account: String) -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var result: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess,
              let data = result as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    static func delete(_ account: String) {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
        SecItemDelete(query as CFDictionary)
    }
}
