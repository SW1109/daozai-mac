import AppKit
import SwiftUI

/// 设置 → AI 额度。
struct QuotaSettings: View {
    @ObservedObject var quota: QuotaService
    @ObservedObject var form: QuotaAddForm
    @ObservedObject var clock: ClockService
    @ObservedObject var scan: QuotaScanState
    @ObservedObject var editState: QuotaEditState

    var body: some View {
        SettingsStack {
            SettingsSection("已连接的账号") {
                if quota.accounts.isEmpty {
                    SettingsHint("还没有连接。可以先点「扫描本机登录」，自动找到 Codex、Kimi、Kiro、Claude、Antigravity 的登录。")
                }
                ForEach(quota.accounts) { account in
                    if account.id != quota.accounts.first?.id { SettingsDivider() }
                    QuotaAccountRow(account: account, quota: quota, editState: editState, now: clock.now)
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
                SettingsHint("每 5 分钟刷新一次；服务端要求限流或登录失效时会自动放慢。API Key、Cookie 和浏览器授权只保存在本机钥匙串；登录文件只读，不会续期或改写。")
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

struct QuotaAccountRow: View {
    let account: QuotaAccount
    @ObservedObject var quota: QuotaService
    @ObservedObject var editState: QuotaEditState
    let now: Date

    private var tintColor: Color {
        let c = account.displayTint
        return Color(red: c.0, green: c.1, blue: c.2)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .center, spacing: 10) {
                ZStack {
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(tintColor.opacity(0.2))
                    Circle().fill(tintColor).frame(width: 9, height: 9)
                }
                .frame(width: 26, height: 26)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(account.alias)
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(SettingsPalette.primary)
                        if account.pinned {
                            Image(systemName: "pin.fill").font(.caption2).foregroundStyle(.secondary)
                        }
                    }
                    Text(subtitle)
                        .font(.system(size: 11.5))
                        .foregroundStyle(quota.errors[account.id] != nil ? SettingsPalette.warning : SettingsPalette.secondary)
                        .lineLimit(2)
                }
                Spacer()
                if quota.refreshing.contains(account.id) {
                    ProgressView().controlSize(.small)
                }
                Toggle("", isOn: Binding(get: { account.enabled }, set: { quota.setEnabled($0, for: account.id) }))
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .controlSize(.small)
                Menu {
                    Button("立即刷新") { quota.refresh(account.id) }
                    Button("重命名…") { editState.begin(account) }
                    Button(account.pinned ? "取消置顶" : "置顶") { quota.setPinned(!account.pinned, for: account.id) }
                    Menu("配色") {
                        Button {
                            quota.setColor(nil, for: account.id)
                        } label: {
                            if account.customColor == nil {
                                Label("跟随默认", systemImage: "checkmark")
                            } else {
                                Text("跟随默认")
                            }
                        }
                        Divider()
                        ForEach(QuotaColor.allCases) { color in
                            Button {
                                quota.setColor(color, for: account.id)
                            } label: {
                                if account.customColor == color {
                                    Label(color.label, systemImage: "checkmark")
                                } else {
                                    Text(color.label)
                                }
                            }
                        }
                    }
                    if !account.source.isEmpty, account.source.hasPrefix("/") {
                        Button("在访达中显示") {
                            NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: account.source)])
                        }
                    }
                    Divider()
                    Button("删除", role: .destructive) { quota.remove(account) }
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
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

    private var subtitle: String {
        var parts = [account.provider.name]
        if let error = quota.errors[account.id] {
            parts.append(error)
        } else if let snapshot = quota.snapshots[account.id] {
            if !snapshot.plan.isEmpty { parts.append(snapshot.plan) }
            parts.append(snapshot.summary)
            parts.append("更新于 " + QuotaRow.ago(snapshot.at, now: now))
        } else {
            parts.append(account.enabled ? "等待刷新" : "已停用")
        }
        return parts.joined(separator: " · ")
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
