import AppKit
import Combine
import SwiftUI

/// 展开后的「邮件」页：可按邮箱和收信日期筛选最近的邮件，点一封打开阅读窗口。
/// 右键一封邮件可以标为已读 / 未读、移到回收站；「回收站」里可以恢复。
struct MailPage: View {
    @ObservedObject var mail: MailService
    @ObservedObject var codes: CodeCenter
    /// 不在整页订阅每秒时钟，避免顶部筛选下拉菜单和日期选择器每秒被重建关闭。
    let clock: ClockService

    private static let blue = Color(red: 0.35, green: 0.62, blue: 1)

    var body: some View {
        if mail.accounts.isEmpty {
            VStack(spacing: 6) {
                Image(systemName: "envelope")
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(Color.ink.opacity(0.5))
                Text("还没有添加邮箱")
                    .font(.system(size: 13, weight: .semibold))
                Text("支持 QQ、163、126、腾讯企业邮、iCloud、Gmail 和自定义 IMAP")
                    .font(.system(size: 11))
                    .foregroundStyle(Color.ink.opacity(0.5))
                Button("添加邮箱") {
                    NotificationCenter.default.post(name: .daozaiOpenSettings, object: "mail")
                }
                .buttonStyle(.plain)
                .font(.system(size: 11, weight: .semibold))
                .padding(.horizontal, 10)
                .padding(.vertical, 4)
                .background(Capsule().fill(Color.ink.opacity(0.14)))
            }
        } else {
            VStack(alignment: .leading, spacing: 5) {
                header
                filters
                list
            }
            .foregroundStyle(Color.ink)
            .onDisappear { mail.endSearch() }
        }
    }

    private var header: some View {
        HStack(spacing: 6) {
            tab("收件箱", selected: !mail.showTrash) { mail.showTrash = false }
            let unread = mail.unreadCount
            if unread > 0 && !mail.showTrash {
                Text("\(unread)")
                    .font(.system(size: 9.5, weight: .bold))
                    .monospacedDigit()
                    .foregroundStyle(Color.white)
                    .padding(.horizontal, 5)
                    .frame(height: 15)
                    .background(Capsule().fill(Self.blue))
                    .contentTransition(.numericText())
            }
            tab("回收站", selected: mail.showTrash) { mail.showTrash = true }
            Spacer(minLength: 4)
            Text(mail.notice ?? status)
                .font(.system(size: 9.5))
                .foregroundStyle(mail.notice == nil ? Color.ink.opacity(0.4) : Color.orange)
                .lineLimit(1)
                .truncationMode(.middle)
                .animation(.easeOut(duration: 0.2), value: mail.notice)
            Button {
                withAnimation(Motion.page) { mail.unreadOnly.toggle() }
            } label: {
                Image(systemName: mail.unreadOnly ? "line.3.horizontal.decrease.circle.fill" : "line.3.horizontal.decrease.circle")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(mail.unreadOnly ? Self.blue : Color.ink.opacity(0.55))
                    .frame(width: 20, height: 20)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(mail.unreadOnly ? "显示全部邮件" : "只看未读")
            if mail.isSearching {
                HStack(spacing: 4) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 9.5, weight: .semibold))
                        .foregroundStyle(Color.ink.opacity(0.5))
                    IslandTextField(
                        text: $mail.searchQuery,
                        placeholder: "搜主题 / 发件人…",
                        focusRequest: mail.searchFocusRequest,
                        fontSize: 10.5,
                        onSubmit: {},
                        onCancel: { withAnimation(Motion.page) { mail.endSearch() } }
                    )
                    .frame(width: 96, height: 16)
                    Button {
                        withAnimation(Motion.page) { mail.endSearch() }
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 10))
                            .foregroundStyle(Color.ink.opacity(0.45))
                    }
                    .buttonStyle(.plain)
                    .help("关闭搜索（Esc）")
                }
                .padding(.horizontal, 6)
                .frame(height: 20)
                .background(Capsule().fill(Color.ink.opacity(0.11)))
                .transition(.opacity.combined(with: .scale(scale: 0.94)))
            } else {
                Button {
                    withAnimation(Motion.page) { mail.beginSearch() }
                } label: {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(Color.ink.opacity(0.55))
                        .frame(width: 20, height: 20)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("按关键词检索邮件")
            }
            Button {
                mail.refreshNow()
            } label: {
                Image(systemName: "arrow.clockwise")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(Color.ink.opacity(0.55))
                    .frame(width: 20, height: 20)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(mail.showTrash && mail.loadingTrash)
            .help(mail.showTrash ? "刷新回收站" : "立即刷新收件箱")
            if mail.canMarkAllRead {
                Button("全部已读") {
                    withAnimation(.spring(response: 0.3, dampingFraction: 0.85)) { mail.markAllRead() }
                }
                .buttonStyle(.plain)
                .font(.system(size: 10, weight: .semibold))
                .padding(.horizontal, 8)
                .frame(height: 20)
                .background(Capsule().fill(Color.ink.opacity(0.1)))
                .help("将当前邮箱中已加载的未读邮件标为已读")
                .transition(.opacity)
            }
        }
        .animation(.easeOut(duration: 0.2), value: mail.unreadCount)
    }

    private var filters: some View {
        HStack(spacing: 8) {
            if mail.enabledAccounts.count > 1 {
                Menu {
                    Picker("邮箱", selection: $mail.accountFilter) {
                        Text("全部邮箱").tag(String?.none)
                        ForEach(mail.enabledAccounts) { account in
                            Text(account.email).tag(Optional(account.id))
                        }
                    }
                } label: {
                    Label(mail.enabledAccounts.first { $0.id == mail.accountFilter }?.email ?? "全部邮箱", systemImage: "tray")
                        .lineLimit(1)
                }
                .menuStyle(.borderlessButton)
                .accessibilityLabel("筛选邮箱")
                .fixedSize(horizontal: false, vertical: true)
            }
            Menu {
                Button("不限日期") { mail.receivedSince = nil }
                Button("今天起") { mail.receivedSince = Date() }
                Button("最近 7 天") {
                    mail.receivedSince = Calendar.current.date(byAdding: .day, value: -6, to: Date())
                }
                if mail.receivedSince == nil {
                    Button("指定起始日期…") { mail.receivedSince = Date() }
                }
            } label: {
                Label(mail.receivedSince == nil ? "不限日期" : "起始日期", systemImage: "calendar")
            }
            .menuStyle(.borderlessButton)
            .accessibilityLabel("筛选收信日期")
            .fixedSize()

            if mail.receivedSince != nil {
                DatePicker("起始日期", selection: Binding(
                    get: { mail.receivedSince ?? Date() },
                    set: { mail.receivedSince = $0 }
                ), displayedComponents: .date)
                .datePickerStyle(.field)
                .labelsHidden()
                .fixedSize()
            }
            Spacer(minLength: 0)
            if mail.accountFilter != nil || mail.receivedSince != nil || !mail.searchQuery.isEmpty {
                Button {
                    mail.accountFilter = nil
                    mail.receivedSince = nil
                    mail.endSearch()
                } label: {
                    Image(systemName: "xmark.circle.fill")
                }
                .buttonStyle(.plain)
                .foregroundStyle(Color.ink.opacity(0.55))
                .accessibilityLabel("清除邮箱、日期与搜索筛选")
                .help("清除筛选")
            }
        }
        .font(.system(size: 10.5, weight: .medium))
        .help("筛选已加载的最近邮件")
    }

    private func tab(_ title: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button {
            withAnimation(Motion.page, action)
        } label: {
            Text(title)
                .font(.system(size: 12, weight: selected ? .bold : .medium))
                .foregroundStyle(Color.ink.opacity(selected ? 1 : 0.45))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private var list: some View {
        let items = mail.visible
        if mail.recent.isEmpty && !mail.showTrash && mail.enabledAccounts.contains(where: {
            mail.statuses[$0.id] == nil || mail.statuses[$0.id] == .connecting
        }) {
            VStack(spacing: 4) {
                ProgressView().controlSize(.small)
                Text("正在读取最近的邮件…")
                    .font(.system(size: 10.5))
                    .foregroundStyle(Color.ink.opacity(0.45))
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if mail.showTrash && mail.loadingTrash && items.isEmpty {
            VStack(spacing: 4) {
                ProgressView().controlSize(.small)
                Text("正在读取回收站…")
                    .font(.system(size: 10.5))
                    .foregroundStyle(Color.ink.opacity(0.45))
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if items.isEmpty {
            VStack(spacing: 4) {
                Image(systemName: mail.showTrash ? "trash" : "tray")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(Color.ink.opacity(0.4))
                Text(emptyText)
                    .font(.system(size: 10.5))
                    .foregroundStyle(Color.ink.opacity(0.5))
                    .multilineTextAlignment(.center)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            TimelineView(.periodic(from: .now, by: 15)) { context in
                let now = context.date
                ScrollView(.vertical, showsIndicators: false) {
                    VStack(spacing: 2) {
                        ForEach(items) { item in
                            let hidden = mail.codeHidden(item, now: now)
                            MailRow(item: item, unread: mail.isUnread(item), now: now,
                                    copied: item.code != nil && codes.lastCopied == item.code,
                                    hidden: hidden, busy: mail.busy.contains(item.id),
                                    trashView: mail.showTrash,
                                    open: { mail.open(item) },
                                    copy: {
                                        if let code = item.code {
                                            codes.copy(code)
                                            if hidden { mail.reveal(item) }
                                        }
                                    },
                                    toggleRead: { mail.toggleRead(item) },
                                    trash: { withAnimation(Motion.page) { mail.moveToTrash(item) } },
                                    restore: { withAnimation(Motion.page) { mail.restore(item) } })
                        }
                    }
                    .padding(.bottom, 4)
                    .animation(.spring(response: 0.35, dampingFraction: 0.85), value: items.map { $0.id })
                }
            }
        }
    }

    private var emptyText: String {
        if mail.accountFilter != nil || mail.receivedSince != nil || !mail.searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return "已加载的邮件中没有符合筛选条件的结果"
        }
        if mail.showTrash {
            return mail.syncToServer() ? "回收站是空的" : "本机回收站是空的\n右键邮件可以移到这里"
        }
        return mail.unreadOnly ? "没有未读邮件" : "收件箱里没有邮件"
    }

    private var status: String {
        let enabled = mail.accounts.filter { $0.enabled }
        if enabled.isEmpty { return "邮箱都已暂停" }
        let problems = enabled.filter { mail.statuses[$0.id]?.isProblem == true }.count
        if problems > 0 { return "\(problems) 个邮箱连接有问题" }
        if mail.showTrash { return mail.syncToServer() ? "邮箱的回收站" : "只在本机" }
        return enabled.count == 1 ? enabled[0].email : "\(enabled.count) 个邮箱"
    }
}

struct MailRow: View {
    let item: MailItem
    let unread: Bool
    let now: Date
    let copied: Bool
    /// 验证码已经自动遮住。
    let hidden: Bool
    /// 正在和服务器同步。
    let busy: Bool
    let trashView: Bool
    let open: () -> Void
    let copy: () -> Void
    let toggleRead: () -> Void
    let trash: () -> Void
    let restore: () -> Void

    private static let blue = Color(red: 0.35, green: 0.62, blue: 1)

    var body: some View {
        HStack(spacing: 8) {
            Button(action: open) {
                HStack(spacing: 8) {
                    Circle()
                        .fill(unread ? Self.blue : Color.clear)
                        .frame(width: 6, height: 6)
                    VStack(alignment: .leading, spacing: 1) {
                        HStack(spacing: 6) {
                            Text(item.from)
                                .font(.system(size: 11.5, weight: unread ? .bold : .semibold))
                                .lineLimit(1)
                            if item.meeting != nil {
                                Image(systemName: "calendar.badge.plus")
                                    .font(.system(size: 9, weight: .semibold))
                                    .foregroundStyle(Color.orange)
                                    .help("会议邀请")
                            }
                            Spacer(minLength: 4)
                            if busy {
                                ProgressView().controlSize(.mini)
                            }
                            Text(MailRow.time(item.date, now: now))
                                .font(.system(size: 9.5))
                                .monospacedDigit()
                                .foregroundStyle(Color.ink.opacity(0.4))
                        }
                        Text(hidden ? MailPrivacy.mask(item.subject, code: item.code ?? "") : item.subject)
                            .font(.system(size: 10.5, weight: unread ? .semibold : .regular))
                            .foregroundStyle(Color.ink.opacity(unread ? 0.9 : 0.6))
                            .lineLimit(1)
                    }
                }
                .padding(.horizontal, 6)
                .padding(.vertical, 4)
                .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.ink.opacity(unread ? 0.07 : 0.03)))
                .contentShape(Rectangle())
            }
            .buttonStyle(PressScaleStyle())
            .help("点按阅读全文，右键整理")
            if trashView {
                Button(action: restore) {
                    Label("恢复", systemImage: "arrow.uturn.backward")
                        .font(.system(size: 10, weight: .semibold))
                        .padding(.horizontal, 8)
                        .frame(height: 24)
                        .background(Capsule().fill(Color.ink.opacity(0.1)))
                }
                .buttonStyle(PressScaleStyle())
                .disabled(busy)
                .help("恢复到收件箱")
            } else if let code = item.code {
                Button(action: copy) {
                    HStack(spacing: 3) {
                        Image(systemName: copied ? "checkmark" : (hidden ? "eye.slash.fill" : "key.fill"))
                            .font(.system(size: 8.5, weight: .bold))
                            .contentTransition(.symbolEffect(.replace))
                        Text(hidden ? "••••••" : code)
                            .font(.system(size: 11, weight: .bold, design: .monospaced))
                    }
                    .foregroundStyle(copied ? Color.green : Color.yellow)
                    .padding(.horizontal, 8)
                    .frame(height: 24)
                    .background(Capsule().fill(Color.ink.opacity(0.1)))
                }
                .buttonStyle(PressScaleStyle())
                .help(hidden ? "验证码已自动遮住。点一下复制，并显示 15 秒" : "复制验证码")
                .animation(.spring(response: 0.3, dampingFraction: 0.7), value: copied)
            }
        }
        .opacity(busy ? 0.6 : 1)
        .contextMenu {
            Button("打开") { open() }
            if trashView {
                Button("恢复到收件箱") { restore() }
            } else {
                Button(unread ? "标为已读" : "标为未读") { toggleRead() }
                if item.code != nil { Button("复制验证码") { copy() } }
                Divider()
                Button("移到回收站") { trash() }
            }
        }
    }

    /// 今天显示时间，昨天写「昨天」，更早写日期。
    static func time(_ date: Date, now: Date) -> String {
        let c = Calendar.current
        if c.isDate(date, inSameDayAs: now) { return Formatters.time.string(from: date) }
        if c.isDateInYesterday(date) { return "昨天" }
        let parts = c.dateComponents([.month, .day], from: date)
        return "\(parts.month ?? 0)/\(parts.day ?? 0)"
    }
}

/// 邮件阅读窗口：完整正文按块排版，验证码可以一键复制，正文里的网页链接用浏览器打开，会议邀请可以加入日程。
struct MailReaderView: View {
    @ObservedObject var mail: MailService
    @ObservedObject var codes: CodeCenter
    @ObservedObject var calendar: CalendarService

    var body: some View {
        if let item = mail.reading {
            // 验证码遮住 / 显示切换的那一刻刷新一次。
            let change = mail.codeChange(item)
            TimelineView(.explicit(change.map { [$0.addingTimeInterval(0.05)] } ?? [])) { context in
                content(item, hidden: mail.codeHidden(item, now: context.date))
            }
        } else {
            Text("没有正在阅读的邮件")
                .foregroundStyle(.secondary)
                .frame(minWidth: 520, minHeight: 420)
        }
    }

    @ViewBuilder
    private func content(_ item: MailItem, hidden: Bool) -> some View {
        let code = item.code ?? ""
        let text = item.body.isEmpty ? item.summary : item.body
        let lines = MailFormat.lines(hidden ? MailPrivacy.mask(text, code: code) : text)
        let links = MailFormat.links(item.body)
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 6) {
                Text(hidden ? MailPrivacy.mask(item.subject, code: code) : item.subject)
                    .font(.system(size: 17, weight: .bold))
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 6) {
                    Text(item.from)
                        .font(.system(size: 12, weight: .semibold))
                    Text("→ \(item.accountEmail)")
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                    if item.inTrash {
                        Text("回收站")
                            .font(.system(size: 10.5, weight: .semibold))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 1)
                            .background(Capsule().fill(Color.secondary.opacity(0.18)))
                    }
                    Spacer()
                    Text(Self.fullDate.string(from: item.date))
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                }
                if let shown = item.code {
                    HStack(spacing: 10) {
                        Image(systemName: hidden ? "eye.slash.fill" : "key.fill").foregroundStyle(.yellow)
                        Text(hidden ? "••••••" : shown)
                            .font(.system(size: 20, weight: .bold, design: .monospaced))
                            .textSelection(.enabled)
                        if hidden {
                            Button("显示") { mail.reveal(item) }
                                .controlSize(.small)
                        }
                        Button(codes.lastCopied == shown ? "已复制" : "复制验证码") { codes.copy(shown) }
                            .controlSize(.small)
                        Spacer()
                        if hidden {
                            Text("已自动遮住，显示 15 秒后再遮上")
                                .font(.system(size: 11))
                                .foregroundStyle(.secondary)
                        }
                    }
                    .padding(10)
                    .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Color.yellow.opacity(0.12)))
                }
                if let meeting = item.meeting {
                    meetingCard(meeting)
                }
            }
            .padding(.horizontal, 22)
            .padding(.top, 34)
            .padding(.bottom, 12)
            Divider()
            ScrollView(.vertical) {
                VStack(alignment: .leading, spacing: 3) {
                    ForEach(lines.indices, id: \.self) { index in
                        line(lines[index])
                    }
                    if !links.isEmpty {
                        Divider().padding(.vertical, 8)
                        Text("正文里的链接")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(.secondary)
                        ForEach(links, id: \.absoluteString) { url in
                            Link(destination: url) {
                                Text(url.absoluteString)
                                    .font(.system(size: 11.5))
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                            }
                        }
                    }
                    if item.body.count >= 20000 {
                        Text("正文较长，只显示了前 2 万字")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                            .padding(.top, 8)
                    }
                }
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 22)
                .padding(.vertical, 14)
            }
            Divider()
            footer(item)
                .padding(.horizontal, 22)
                .padding(.vertical, 10)
        }
        .frame(minWidth: 520, minHeight: 420)
    }

    private func footer(_ item: MailItem) -> some View {
        HStack(spacing: 8) {
            Text(mail.notice ?? footerNote(item))
                .font(.system(size: 11))
                .foregroundStyle(mail.notice == nil ? Color.secondary : Color.orange)
                .lineLimit(2)
            Spacer()
            if mail.busy.contains(item.id) {
                ProgressView().controlSize(.small)
            }
            if item.inTrash || mail.localTrashIDs.contains(item.id) {
                Button("恢复到收件箱") { mail.restore(item) }
                    .disabled(mail.busy.contains(item.id))
            } else {
                Button(mail.isUnread(item) ? "标为已读" : "标为未读") { mail.toggleRead(item) }
                    .disabled(mail.busy.contains(item.id))
                Button("移到回收站") { mail.moveToTrash(item) }
                    .disabled(mail.busy.contains(item.id))
            }
            if let link = mail.accounts.first(where: { $0.id == item.accountID })?.provider.setupLink,
               let url = URL(string: link.url) {
                Button("打开网页邮箱") { NSWorkspace.shared.open(url) }
            }
        }
    }

    private func footerNote(_ item: MailItem) -> String {
        if mail.syncToServer() { return "已读、未读、回收站会同步到邮箱服务器" }
        return "只在岛仔里整理，不会改动邮箱服务器上的邮件"
    }

    // MARK: - 会议邀请

    @ViewBuilder
    private func meetingCard(_ meeting: MailMeeting) -> some View {
        let added = calendar.contains(title: meeting.title, start: meeting.start)
        HStack(spacing: 10) {
            Image(systemName: "calendar.badge.plus")
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(.orange)
            VStack(alignment: .leading, spacing: 2) {
                Text(meeting.title)
                    .font(.system(size: 13, weight: .semibold))
                    .lineLimit(2)
                Text(Self.meetingTime(meeting))
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
            }
            Spacer()
            if added {
                Label("已在日程中", systemImage: "checkmark.circle.fill")
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(.green)
            } else {
                Button(calendar.access == .notDetermined ? "允许访问日历" : "加入日程") { add(meeting) }
                    .controlSize(.small)
            }
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Color.orange.opacity(0.1)))
    }

    private func add(_ meeting: MailMeeting) {
        guard calendar.access == .granted || calendar.access == .writeOnly else {
            calendar.requestAccess()
            return
        }
        let end = meeting.end ?? meeting.start.addingTimeInterval(3600)
        let draft = EventDraft(
            id: nil,
            title: meeting.title,
            allDay: meeting.allDay,
            // 全天日程的结束日是开区间（第二天零点），存的时候算到前一天。
            start: meeting.start,
            end: meeting.allDay ? max(meeting.start, end.addingTimeInterval(-1)) : end,
            calendarID: calendar.newEventCalendarID,
            alarm: calendar.defaultAlarm >= 0 ? calendar.defaultAlarm : nil
        )
        do {
            try calendar.save(draft)
            mail.say("已加入日程")
        } catch let error as CalendarError {
            mail.say(error.message)
        } catch {
            mail.say(error.localizedDescription)
        }
    }

    static func meetingTime(_ meeting: MailMeeting) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateFormat = "M月d日 EEE"
        let day = formatter.string(from: meeting.start)
        if meeting.allDay { return day + " 全天" }
        let start = Formatters.time.string(from: meeting.start)
        guard let end = meeting.end else { return "\(day) \(start)" }
        if Calendar.current.isDate(end, inSameDayAs: meeting.start) {
            return "\(day) \(start)–\(Formatters.time.string(from: end))"
        }
        return "\(day) \(start) – \(formatter.string(from: end)) \(Formatters.time.string(from: end))"
    }

    @ViewBuilder
    private func line(_ line: MailFormat.Line) -> some View {
        switch line.kind {
        case .title:
            Text(line.text).font(.system(size: 17, weight: .bold)).padding(.top, 6)
        case .heading:
            Text(line.text).font(.system(size: 14, weight: .semibold)).padding(.top, 6)
        case .body:
            Text(line.text).font(.system(size: 13.5)).fixedSize(horizontal: false, vertical: true)
        case .bullet:
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text("•")
                Text(line.text).fixedSize(horizontal: false, vertical: true)
            }
            .font(.system(size: 13.5))
            .padding(.leading, 12)
        case .numbered:
            Text(line.text).font(.system(size: 13.5)).padding(.leading, 12).fixedSize(horizontal: false, vertical: true)
        case .quote:
            HStack(alignment: .top, spacing: 8) {
                Rectangle().fill(Color.secondary.opacity(0.5)).frame(width: 2)
                Text(line.text).font(.system(size: 13)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            .padding(.leading, 6)
        case .gap:
            Color.clear.frame(height: 8)
        case .divider:
            Divider().padding(.vertical, 6)
        }
    }

    private static let fullDate: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "zh_CN")
        f.dateFormat = "yyyy年M月d日 HH:mm"
        return f
    }()
}

/// 阅读窗口：选中一封邮件时打开，关窗时清空。
@MainActor
final class MailReaderWindow {
    private var window: NSWindow?
    private var cancellable: AnyCancellable?
    private let mail: MailService
    private let codes: CodeCenter
    private let calendar: CalendarService

    init(mail: MailService, codes: CodeCenter, calendar: CalendarService) {
        self.mail = mail
        self.codes = codes
        self.calendar = calendar
        cancellable = mail.$reading
            .receive(on: RunLoop.main)
            .sink { [weak self] item in
                if item != nil { self?.show() }
            }
    }

    private func show() {
        if window == nil {
            let host = NSHostingController(rootView: MailReaderView(mail: mail, codes: codes, calendar: calendar))
            host.sizingOptions = [.minSize]
            let window = NSWindow(contentViewController: host)
            window.title = "邮件"
            window.styleMask = [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView]
            window.titlebarAppearsTransparent = true
            window.isReleasedWhenClosed = false
            window.setContentSize(NSSize(width: 640, height: 620))
            window.setFrameAutosaveName("DaozaiMailReader")
            if window.frame.origin == .zero { window.center() }
            NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: window, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.mail.reading = nil }
            }
            self.window = window
        }
        NSApp.activate()
        window?.makeKeyAndOrderFront(nil)
    }
}
