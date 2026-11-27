import AppKit
import ApplicationServices

/// Dock 上一个应用图标的红点。
struct DockBadge: Equatable, Sendable {
    var bundleID: String?
    var name: String
    var appURL: URL?
    /// 红点上的原文：「3」「99+」「•」……
    var label: String
}

/// 读取 Dock 图标上的红点（辅助功能接口）。
///
/// 岛仔 Windows 版监听任务栏图标闪烁，只知道「有新消息」；macOS 上应用把未读数写在 Dock 图标的红点里，
/// 读到的是具体数字，而且不读取任何聊天内容。需要在「系统设置 → 隐私与安全性 → 辅助功能」里允许岛仔
/// （用 make run 运行时是允许「终端」）。
final class DockBadgeReader: @unchecked Sendable {
    private var dockPID: pid_t = 0
    private var dock: AXUIElement?
    private var bundleCache: [String: String] = [:]

    static var isTrusted: Bool { AXIsProcessTrusted() }

    /// 弹出系统的授权提示（只在用户主动点按钮时调用）。
    static func requestTrust() {
        let options = ["AXTrustedCheckOptionPrompt": true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(options)
    }

    static func openPrivacySettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }

    enum Failure: Error {
        case notTrusted
        case dockUnavailable
    }

    /// 读一次所有带红点的应用。在后台线程调用。
    func read() throws -> [DockBadge] {
        guard AXIsProcessTrusted() else {
            dock = nil
            throw Failure.notTrusted
        }
        guard let element = dockElement() else { throw Failure.dockUnavailable }

        var badges: [DockBadge] = []
        guard let lists = Self.children(element) else {
            // Dock 重启后旧的元素失效，下次重新获取。
            dock = nil
            throw Failure.dockUnavailable
        }
        for list in lists where Self.string(list, "AXRole") == "AXList" {
            for item in Self.children(list) ?? [] {
                guard Self.string(item, "AXSubrole") == "AXApplicationDockItem",
                      let label = Self.string(item, "AXStatusLabel")?.trimmingCharacters(in: .whitespacesAndNewlines),
                      !label.isEmpty else { continue }
                let url = Self.url(item, "AXURL")
                badges.append(DockBadge(
                    bundleID: url.flatMap(bundleID(for:)),
                    name: Self.string(item, "AXTitle") ?? url?.deletingPathExtension().lastPathComponent ?? "",
                    appURL: url,
                    label: label
                ))
            }
        }
        return badges
    }

    private func dockElement() -> AXUIElement? {
        guard let app = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.dock").first else { return nil }
        if app.processIdentifier != dockPID || dock == nil {
            dockPID = app.processIdentifier
            let element = AXUIElementCreateApplication(dockPID)
            AXUIElementSetMessagingTimeout(element, 1.0)
            dock = element
        }
        return dock
    }

    private func bundleID(for url: URL) -> String? {
        if let cached = bundleCache[url.path] { return cached }
        let id = Bundle(url: url)?.bundleIdentifier
        if let id { bundleCache[url.path] = id }
        return id
    }

    private static func value(_ element: AXUIElement, _ attribute: String) -> CFTypeRef? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success else { return nil }
        return value
    }

    private static func children(_ element: AXUIElement) -> [AXUIElement]? {
        value(element, "AXChildren") as? [AXUIElement]
    }

    private static func string(_ element: AXUIElement, _ attribute: String) -> String? {
        value(element, attribute) as? String
    }

    private static func url(_ element: AXUIElement, _ attribute: String) -> URL? {
        guard let raw = value(element, attribute) else { return nil }
        if let url = raw as? URL { return url }
        if let text = raw as? String { return URL(string: text) }
        return nil
    }
}

/// 岛仔支持的消息客户端（与 Windows 版相同的五个）。
enum MessengerApp: String, CaseIterable, Identifiable, Codable {
    case wechat, qq, wecom, feishu, dingtalk

    var id: String { rawValue }

    var name: String {
        switch self {
        case .wechat: return "微信"
        case .qq: return "QQ"
        case .wecom: return "企业微信"
        case .feishu: return "飞书"
        case .dingtalk: return "钉钉"
        }
    }

    var bundleIDs: [String] {
        switch self {
        case .wechat: return ["com.tencent.xinWeChat"]
        case .qq: return ["com.tencent.qq"]
        case .wecom: return ["com.tencent.WeWorkMac"]
        case .feishu: return ["com.electron.lark", "com.bytedance.lark", "com.bytedance.feishu", "com.larksuite.lark"]
        case .dingtalk: return ["com.alibaba.DingTalkMac"]
        }
    }

    /// Dock 上显示的名字（随系统语言变化），找不到 bundle 标识时按名字认。
    var dockNames: [String] {
        switch self {
        case .wechat: return ["微信", "WeChat", "Weixin"]
        case .qq: return ["QQ"]
        case .wecom: return ["企业微信", "WeCom", "WeWork", "企業微信"]
        case .feishu: return ["飞书", "Feishu", "Lark", "飛書"]
        case .dingtalk: return ["钉钉", "DingTalk", "釘釘"]
        }
    }

    static func match(_ badge: DockBadge) -> MessengerApp? {
        if let id = badge.bundleID {
            if let found = allCases.first(where: { $0.bundleIDs.contains(id) }) { return found }
        }
        let name = badge.name.trimmingCharacters(in: .whitespaces)
        return allCases.first { app in app.dockNames.contains { $0.caseInsensitiveCompare(name) == .orderedSame } }
    }
}

/// 红点的含义：具体数字、「99+」，或者只是一个点。
struct UnreadCount: Equatable {
    /// 能读出的数字；只有一个点时为 nil。
    var value: Int?
    /// 「99+」这类只给下限的写法。
    var atLeast: Bool

    init(label: String) {
        let trimmed = label.trimmingCharacters(in: .whitespacesAndNewlines)
        let plus = trimmed.hasSuffix("+")
        let digits = String(trimmed.unicodeScalars.filter { ("0"..."9").contains($0) }.map { Character($0) })
        // 有的应用把数字写成全角或带空格，只要整串都是数字（可带结尾 +）就认。
        let onlyDigits = !digits.isEmpty && trimmed.unicodeScalars.allSatisfy { ("0"..."9").contains($0) || $0 == "+" || $0 == " " }
        value = onlyDigits ? Int(digits) : nil
        atLeast = plus && onlyDigits
    }

    var text: String {
        guard let value else { return "•" }
        return atLeast ? "\(value)+" : "\(value)"
    }

    /// 比较新旧红点：数字变大、或者从没有到有，才算「来了新消息」。
    func isIncrease(from old: UnreadCount?) -> Bool {
        guard let old else { return true }
        switch (old.value, value) {
        case let (before?, after?): return after > before
        case (nil, _?): return false
        case (_, nil): return false
        }
    }
}
