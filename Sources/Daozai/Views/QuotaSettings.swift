import AppKit
import SwiftUI

/// 设置 → AI 额度。
struct QuotaSettings: View {
    @ObservedObject var quota: QuotaService
    @ObservedObject var form: QuotaAddForm
    /// 不直接订阅每秒心跳：仅由行内副标题按 30 秒局部刷新相对时间，避免整页重绘打断菜单、配色子菜单与输入框。
    let clock: ClockService
    @ObservedObject var scan: QuotaScanState
    @ObservedObject var editState: QuotaEditState

    var body: some View {
        SettingsStack {
            SettingsSection("已连接的账号") {
                if quota.accounts.isEmpty {
                    SettingsHint("还没有连接。可以先点「扫描本机登录」，自动找到 Codex、Kimi、Kiro、Claude、Antigravity 的登录。")
                }
                let total = quota.accounts.count
                ForEach(Array(quota.accounts.enumerated()), id: \.element.id) { index, account in
                    if index > 0 { SettingsDivider() }
                    QuotaAccountRow(
                        account: account,
                        index: index,
                        total: total,
                        quota: quota,
                        editState: editState
                    )
                }
                if total > 1 {
                    SettingsHint("按这里从上到下的顺序在岛上「额度」页展示；带图钉的账号优先在收起态常驻显示，点左侧圆点可直接换配色。")
                } else if total == 1 {
                    SettingsHint("点左侧彩色圆点或右侧菜单里的「配色」可自定义圆环和标识颜色。")
                }
                if !quota.accounts.isEmpty { SettingsDivider() }
                HStack {
                    Button("添加账号…") {
                        withAnimation(.spring(response: 0.3, dampingFraction: 0.85)) { form.present() }
                    }
                    .buttonStyle(SettingsButtonStyle(prominent: true))
                    .disabled(form.isPresented)
                    Button("扫描本机登录") {
                        let added = quota.discoverLocal()
                        scan.message = added > 0 ? "新增 \(added) 个账号" : "没有找到新的本机登录"
                    }
                    Button("全部刷新") { quota.refreshAll() }
                        .disabled(quota.accounts.isEmpty)
                    Spacer()
                    if let message = scan.message {
                        Text(message).font(.caption).foregroundStyle(.secondary)
                    }
                }
            }

            if form.isPresented {
                QuotaAddFormView(form: form)
            }

            SettingsSection("提醒") {
                SettingToggle("额度低于 10% 时在刘海处提醒", isOn: $quota.lowAlert)
                SettingsHint("正常每 5 分钟刷新。网络失败会延后重试，登录失效时暂停该账号。重新登录后可在账号菜单里点「立即刷新」。各账号凭据保存在「岛仔凭据保险箱」。")
            }
        }
    }
}

/// 「扫描本机登录」的结果提示。
@MainActor
final class QuotaScanState: ObservableObject {
    @Published var message: String?
}

/// 账号重命名的内联编辑状态。
@MainActor
final class QuotaEditState: ObservableObject {
    @Published var editingID: String?
    @Published var draftAlias = ""

    func begin(_ account: QuotaAccount) {
        editingID = account.id
        draftAlias = account.alias
    }

    func cancel() {
        editingID = nil
        draftAlias = ""
    }
}

/// 仅负责按 30 秒局部刷新副标题里的「更新于 X 分钟前」，避免触发整行和菜单重绘。
private struct QuotaAccountSubtitle: View {
    let providerName: String
    let enabled: Bool
    let snapshot: QuotaSnapshot?
    let error: String?

    var body: some View {
        TimelineView(.periodic(from: .now, by: 30)) { context in
            Text(text(now: context.date))
                .font(.system(size: 11.5))
                .foregroundStyle(error != nil ? SettingsPalette.warning : SettingsPalette.secondary)
                .lineLimit(2)
                .help(text(now: context.date))
        }
    }

    private func text(now: Date) -> String {
        var parts = [providerName]
        if !enabled {
            parts.append("已停用")
        } else if let error {
            parts.append(error)
            if let snapshot { parts.append("上次数据 " + QuotaRow.ago(snapshot.at, now: now)) }
        } else if let snapshot {
            if !snapshot.plan.isEmpty { parts.append(snapshot.plan) }
            parts.append(snapshot.summary)
            parts.append("更新于 " + QuotaRow.ago(snapshot.at, now: now))
        } else {
            parts.append("等待刷新")
        }
        return parts.joined(separator: " · ")
    }
}

/// 原生 AppKit 弹出菜单按钮：菜单弹出期间运行独立原生菜单跟踪循环，
/// 完全不受 SwiftUI 后台刷新干扰，彻底避免嵌套「配色」子菜单悬停闪退。
private struct NativeMenuButton<Content: View>: View {
    let buildMenu: () -> NSMenu
    let helpText: String
    @ViewBuilder let content: () -> Content

    var body: some View {
        content()
            .overlay(NativeMenuTrigger(buildMenu: buildMenu, helpText: helpText))
    }
}

private struct NativeMenuTrigger: NSViewRepresentable {
    let buildMenu: () -> NSMenu
    let helpText: String

    func makeCoordinator() -> Coordinator { Coordinator(buildMenu: buildMenu) }

    func makeNSView(context: Context) -> NSButton {
        let button = NSButton(title: "", target: context.coordinator, action: #selector(Coordinator.showMenu(_:)))
        button.isBordered = false
        button.isTransparent = true
        button.toolTip = helpText
        return button
    }

    func updateNSView(_ nsView: NSButton, context: Context) {
        context.coordinator.buildMenu = buildMenu
        nsView.toolTip = helpText
    }

    @MainActor
    final class Coordinator: NSObject {
        var buildMenu: () -> NSMenu
        private var retainedMenu: NSMenu?

        init(buildMenu: @escaping () -> NSMenu) {
            self.buildMenu = buildMenu
        }

        @objc func showMenu(_ sender: NSButton) {
            let menu = buildMenu()
            retainedMenu = menu
            menu.popUp(positioning: nil, at: NSPoint(x: 0, y: sender.bounds.height + 4), in: sender)
            retainedMenu = nil
        }
    }
}

/// 给原生 NSMenuItem 挂载闭包的轻量代理，随菜单生命周期自动释放。
@MainActor
private final class MenuClosureItem: NSMenuItem {
    private var handler: (() -> Void)?

    init(title: String, symbol: String? = nil, dotColor: (Double, Double, Double)? = nil, checked: Bool = false, enabled: Bool = true, handler: @escaping () -> Void) {
        self.handler = handler
        super.init(title: title, action: #selector(invoke), keyEquivalent: "")
        self.target = self
        self.state = checked ? .on : .off
        self.isEnabled = enabled
        if let dotColor {
            self.image = Self.swatchImage(dotColor)
        } else if let symbol {
            self.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
        }
    }

    @available(*, unavailable)
    required init(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    @objc private func invoke() {
        handler?()
    }

    private static func swatchImage(_ rgb: (Double, Double, Double)) -> NSImage {
        let size = NSSize(width: 11, height: 11)
        let image = NSImage(size: size, flipped: false) { rect in
            let inset = rect.insetBy(dx: 1, dy: 1)
            NSColor(srgbRed: rgb.0, green: rgb.1, blue: rgb.2, alpha: 1).setFill()
            NSBezierPath(ovalIn: inset).fill()
            NSColor.labelColor.withAlphaComponent(0.16).setStroke()
            let stroke = NSBezierPath(ovalIn: inset.insetBy(dx: 0.3, dy: 0.3))
            stroke.lineWidth = 0.6
            stroke.stroke()
            return true
        }
        image.isTemplate = false
        return image
    }
}

struct QuotaAccountRow: View {
    let account: QuotaAccount
    let index: Int
    let total: Int
    @ObservedObject var quota: QuotaService
    @ObservedObject var editState: QuotaEditState

    private var tintColor: Color {
        let c = account.displayTint
        return Color(red: c.0, green: c.1, blue: c.2)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .center, spacing: 10) {
                NativeMenuButton(buildMenu: { buildColorMenu() }, helpText: "点按更换配色") {
                    ZStack {
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .fill(tintColor.opacity(0.2))
                        Circle().fill(tintColor).frame(width: 9, height: 9)
                    }
                    .frame(width: 26, height: 26)
                }
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(account.alias)
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(SettingsPalette.primary)
                        if account.pinned {
                            Image(systemName: "pin.fill")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                                .help("优先在收起态岛上常驻显示")
                        }
                    }
                    QuotaAccountSubtitle(
                        providerName: account.provider.name,
                        enabled: account.enabled,
                        snapshot: quota.snapshots[account.id],
                        error: quota.errors[account.id]
                    )
                }
                Spacer()
                if quota.refreshing.contains(account.id) {
                    ProgressView().controlSize(.small)
                }
                if total > 1 {
                    HStack(spacing: 2) {
                        Button {
                            withAnimation(.spring(response: 0.3, dampingFraction: 0.82)) {
                                quota.move(account.id, offset: -1)
                            }
                        } label: {
                            Image(systemName: "chevron.up").frame(width: 20, height: 20)
                        }
                        .buttonStyle(.borderless)
                        .disabled(index == 0)
                        .help("上移展示顺序")

                        Button {
                            withAnimation(.spring(response: 0.3, dampingFraction: 0.82)) {
                                quota.move(account.id, offset: 1)
                            }
                        } label: {
                            Image(systemName: "chevron.down").frame(width: 20, height: 20)
                        }
                        .buttonStyle(.borderless)
                        .disabled(index >= total - 1)
                        .help("下移展示顺序")
                    }
                }
                Toggle("", isOn: Binding(get: { account.enabled }, set: { quota.setEnabled($0, for: account.id) }))
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .controlSize(.small)
                NativeMenuButton(buildMenu: { buildActionMenu() }, helpText: "更多操作") {
                    Image(systemName: "ellipsis.circle")
                        .font(.system(size: 14))
                        .foregroundStyle(SettingsPalette.secondary)
                        .frame(width: 22, height: 22)
                        .contentShape(Rectangle())
                }
            }

            if editState.editingID == account.id {
                HStack(spacing: 8) {
                    TextField("账号名称", text: $editState.draftAlias)
                        .textFieldStyle(.roundedBorder)
                    Button("取消") { editState.cancel() }
                    Button("保存") {
                        quota.rename(account.id, to: editState.draftAlias)
                        editState.cancel()
                    }
                    .keyboardShortcut(.defaultAction)
                }
                .padding(.leading, 36)
            }
        }
    }

    private func buildColorMenu() -> NSMenu {
        let menu = NSMenu(title: "配色")
        menu.autoenablesItems = false
        menu.addItem(MenuClosureItem(
            title: "跟随默认",
            dotColor: account.provider.tint,
            checked: account.customColor == nil
        ) {
            quota.setColor(nil, for: account.id)
        })
        menu.addItem(.separator())
        for color in QuotaColor.allCases {
            menu.addItem(MenuClosureItem(
                title: color.label,
                dotColor: color.rgb,
                checked: account.customColor == color
            ) {
                quota.setColor(color, for: account.id)
            })
        }
        return menu
    }

    private func buildActionMenu() -> NSMenu {
        let menu = NSMenu()
        menu.autoenablesItems = false
        menu.addItem(MenuClosureItem(title: "立即刷新", symbol: "arrow.clockwise") {
            quota.refresh(account.id)
        })
        menu.addItem(MenuClosureItem(title: "重命名…", symbol: "pencil") {
            editState.begin(account)
        })
        menu.addItem(MenuClosureItem(
            title: account.pinned ? "取消常驻置顶" : "常驻置顶",
            symbol: account.pinned ? "pin.slash" : "pin"
        ) {
            quota.setPinned(!account.pinned, for: account.id)
        })

        let colorItem = NSMenuItem(title: "配色", action: nil, keyEquivalent: "")
        colorItem.submenu = buildColorMenu()
        menu.addItem(colorItem)

        if total > 1 {
            menu.addItem(.separator())
            menu.addItem(MenuClosureItem(title: "上移一位", symbol: "arrow.up", enabled: index > 0) {
                withAnimation(.spring(response: 0.3, dampingFraction: 0.82)) {
                    quota.move(account.id, offset: -1)
                }
            })
            menu.addItem(MenuClosureItem(title: "下移一位", symbol: "arrow.down", enabled: index < total - 1) {
                withAnimation(.spring(response: 0.3, dampingFraction: 0.82)) {
                    quota.move(account.id, offset: 1)
                }
            })
        }

        if !account.source.isEmpty, account.source.hasPrefix("/") {
            menu.addItem(.separator())
            menu.addItem(MenuClosureItem(title: "在访达中显示", symbol: "folder") {
                NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: account.source)])
            })
        }

        menu.addItem(.separator())
        menu.addItem(MenuClosureItem(title: "删除", symbol: "trash") {
            quota.remove(account)
        })
        return menu
    }
}

struct QuotaAddFormView: View {
    @ObservedObject var form: QuotaAddForm

    var body: some View {
        SettingsSection("添加账号") {
            Picker("来源", selection: $form.choice) {
                ForEach(QuotaAddForm.choices) { choice in
                    Text(choice.title).tag(choice)
                }
            }
            TextField("名称（可选）", text: $form.alias, prompt: Text("例如：工作账号"))

            fields

            Text(form.hint)
                .font(.caption)
                .foregroundStyle(.secondary)
            if let link = form.provider.setupLink, let url = URL(string: link.url) {
                Link(link.title, destination: url).font(.caption)
            }
            if let status = form.status {
                HStack(spacing: 6) {
                    if form.busy { ProgressView().controlSize(.small) }
                    Text(status).font(.caption).foregroundStyle(.secondary)
                }
            }
            if let error = form.error {
                Text(error).font(.caption).foregroundStyle(.red)
            }
            HStack {
                Spacer()
                Button("取消") { form.cancel() }
                Button(connectTitle) { form.submit() }
                    .buttonStyle(SettingsButtonStyle(prominent: true))
                    .keyboardShortcut(.defaultAction)
                    .disabled(form.busy)
            }
        }
    }

    private var connectTitle: String {
        if form.busy { return "正在连接…" }
        return form.provider.connection == .browser ? "在浏览器登录" : "连接"
    }

    @ViewBuilder
    private var fields: some View {
        switch form.provider.connection {
        case .loginFile:
            TextField("登录文件", text: $form.path)
        case .claudeLocal:
            Picker("读取", selection: $form.claudeDesktop) {
                Text("Claude Code（状态栏）").tag(false)
                Text("Claude 桌面版").tag(true)
            }
            .pickerStyle(.segmented)
            if !form.claudeDesktop {
                ClaudeCollectorRow(form: form)
            }
        case .apiKey(let regions):
            SecureField(form.provider == .glm ? "套餐 Key" : "API Key", text: $form.key)
            if regions {
                Picker("地区", selection: $form.region) {
                    Text("中国区").tag("cn")
                    Text("国际区").tag("global")
                }
                .pickerStyle(.segmented)
            }
        case .relay:
            TextField("站点地址", text: $form.baseURL, prompt: Text("https://example.com"))
            Picker("协议", selection: $form.relayKind) {
                ForEach(RelayQuota.Kind.allCases) { kind in
                    Text(kind.label).tag(kind)
                }
            }
            switch form.relayKind {
            case .newApiUser:
                SecureField("用户 Access Token", text: $form.userToken)
                TextField("用户 ID", text: $form.userID, prompt: Text("数字，在站点个人设置里可以看到"))
            case .custom:
                SecureField("API Key（{{apiKey}}，可选）", text: $form.key)
                SecureField("Access Token（{{accessToken}}，可选）", text: $form.userToken)
                TextField("用户 ID（{{userId}}，可选）", text: $form.userID)
                VStack(alignment: .leading, spacing: 4) {
                    Text("查询脚本").font(.caption).foregroundStyle(.secondary)
                    TextEditor(text: $form.script)
                        .font(.system(size: 11, design: .monospaced))
                        .frame(height: 140)
                }
            default:
                SecureField("API Key", text: $form.key)
            }
        case .cookie(let needsEmail):
            if needsEmail {
                TextField("Google 账号邮箱", text: $form.email, prompt: Text("name@gmail.com"))
            }
            SecureField("Cookie 请求头", text: $form.cookie)
        case .browser:
            Text("点「在浏览器登录」后会打开默认浏览器，登录完成后回到这里即可。")
                .font(.caption)
                .foregroundStyle(.secondary)
        case .cli:
            TextField("CLI 路径", text: $form.path, prompt: Text("例如 /opt/homebrew/bin/agy"))
        case .retired:
            Text("这个来源已停用。").foregroundStyle(.secondary)
        }
    }
}

struct ClaudeCollectorRow: View {
    @ObservedObject var form: QuotaAddForm

    var body: some View {
        let state = form.claudeCollector
        LabeledContent("状态栏采集") {
            HStack {
                switch state {
                case .installed:
                    Text("已配置").foregroundStyle(.secondary)
                case .notInstalled:
                    Button("配置 Claude Code 状态栏") { form.installClaudeCollector() }
                case .otherStatusLine:
                    Text("已有其他状态栏，未改动").foregroundStyle(.orange)
                case .missingLogin:
                    Text("请先在 Claude Code 登录").foregroundStyle(.orange)
                }
            }
        }
        if state == .otherStatusLine {
            Text("你的 Claude Code 已经配置了别的状态栏命令，岛仔不会覆盖它。可以在那个命令里把 Claude Code 传入的 rate_limits 写到 ~/.claude/daozai-usage.json（格式见 README）。")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }
}
