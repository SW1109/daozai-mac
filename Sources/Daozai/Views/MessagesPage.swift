import AppKit
import SwiftUI

/// 展开后的「消息」页：有未读的应用，点一下打开对应窗口。不读取聊天内容。
struct MessagesPage: View {
    @ObservedObject var unread: UnreadMonitor
    @ObservedObject var prefs: Preferences

    var body: some View {
        switch unread.status {
        case .needsPermission:
            message(symbol: "hand.raised.fill", title: "需要辅助功能权限", detail: "岛仔通过 Dock 图标上的红点读取未读数，不读取聊天内容", button: ("去授权", {
                unread.requestPermission()
                DockBadgeReader.openPrivacySettings()
            }))
        case .off:
            message(symbol: "bell.slash", title: "未读提醒已关闭", detail: "可以在设置里打开", button: ("打开设置", {
                NotificationCenter.default.post(name: .daozaiOpenSettings, object: "messages")
            }))
        case .dockUnavailable:
            message(symbol: "dock.rectangle", title: "暂时读不到 Dock", detail: "Dock 重启后会自动恢复", button: nil)
        case .running:
            if unread.items.isEmpty {
                message(symbol: "checkmark.bubble", title: "没有未读消息", detail: enabledSummary, button: nil)
            } else {
                ScrollView(.vertical, showsIndicators: false) {
                    VStack(spacing: 6) {
                        ForEach(unread.items) { item in
                            MessageRow(item: item) { unread.open(item) }
                        }
                    }
                    .padding(.vertical, 4)
                }
            }
        }
    }

    private var enabledSummary: String {
        let names = MessengerApp.allCases.filter { prefs.unreadApps.contains($0.rawValue) }.map { $0.name }
        if names.isEmpty && !prefs.unreadOtherApps { return "没有勾选任何应用" }
        var text = names.joined(separator: "、")
        if prefs.unreadOtherApps { text += text.isEmpty ? "所有应用" : " 及其他应用" }
        return "正在留意：\(text)"
    }

    private func message(symbol: String, title: String, detail: String, button: (String, () -> Void)?) -> some View {
        VStack(spacing: 6) {
            Image(systemName: symbol)
                .font(.system(size: 20, weight: .semibold))
                .foregroundStyle(Color.ink.opacity(0.5))
            Text(title)
                .font(.system(size: 13, weight: .semibold))
            Text(detail)
                .font(.system(size: 11))
                .foregroundStyle(Color.ink.opacity(0.5))
                .multilineTextAlignment(.center)
                .lineLimit(2)
            if let button {
                Button(button.0, action: button.1)
                    .buttonStyle(.plain)
                    .font(.system(size: 11, weight: .semibold))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
                    .background(Capsule().fill(Color.ink.opacity(0.14)))
            }
        }
    }
}

struct MessageRow: View {
    let item: UnreadItem
    let open: () -> Void

    var body: some View {
        Button(action: open) {
            HStack(spacing: 10) {
                UnreadAppIcon(item: item, size: 26, dot: false)
                VStack(alignment: .leading, spacing: 1) {
                    Text(item.name)
                        .font(.system(size: 12, weight: .semibold))
                    Text(item.count.value == nil ? "有新消息" : "\(item.count.text) 条未读")
                        .font(.system(size: 10))
                        .foregroundStyle(Color.ink.opacity(0.5))
                }
                Spacer(minLength: 0)
                UnreadCountPill(text: item.count.text)
                Image(systemName: "arrow.up.forward.app")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Color.ink.opacity(0.6))
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(RoundedRectangle(cornerRadius: 9).fill(Color.ink.opacity(0.07)))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("打开\(item.name)")
    }
}
