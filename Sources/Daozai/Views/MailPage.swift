import AppKit
import Combine
import SwiftUI

/// 展开后的「邮件」页：最近收到的邮件（所有邮箱合在一起），未读带蓝点，带验证码的可以直接复制；点一封打开阅读窗口。
struct MailPage: View {
    @ObservedObject var mail: MailService
    @ObservedObject var codes: CodeCenter
    @ObservedObject var clock: ClockService

    private static let blue = Color(red: 0.35, green: 0.62, blue: 1)

    var body: some View {
        if mail.accounts.isEmpty {
            VStack(spacing: 6) {
                Image(systemName: "envelope")
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.5))
                Text("还没有添加邮箱")
                    .font(.system(size: 13, weight: .semibold))
                Text("支持 QQ、163、126、腾讯企业邮、iCloud、Gmail 和自定义 IMAP")
                    .font(.system(size: 11))
                    .foregroundStyle(.white.opacity(0.5))
                Button("添加邮箱") {
                    NotificationCenter.default.post(name: .daozaiOpenSettings, object: "mail")
                }
                .buttonStyle(.plain)
                .font(.system(size: 11, weight: .semibold))
                .padding(.horizontal, 10)
                .padding(.vertical, 4)
                .background(Capsule().fill(Color.white.opacity(0.14)))
            }
        } else {
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 6) {
                    Text("收件箱")
                        .font(.system(size: 12, weight: .bold))
                    let unread = mail.unreadCount
                    if unread > 0 {
                        Text("\(unread) 封未读")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(Self.blue)
                            .contentTransition(.numericText())
                            .transition(.opacity)
                    }
                    Spacer()
                    Text(status)
                        .font(.system(size: 9.5))
                        .foregroundStyle(.white.opacity(0.4))
                        .lineLimit(1)
                    if unread > 0 {
                        Button("全部已读") {
                            withAnimation(.spring(response: 0.3, dampingFraction: 0.85)) { mail.markAllRead() }
                        }
                        .buttonStyle(.plain)
                        .font(.system(size: 10, weight: .semibold))
                        .padding(.horizontal, 8)
                        .frame(height: 20)
                        .background(Capsule().fill(Color.white.opacity(0.1)))
                        .transition(.opacity)
                    }
                }
                .animation(.easeOut(duration: 0.2), value: mail.unreadCount)
                if mail.recent.isEmpty {
                    VStack(spacing: 4) {
                        ProgressView().controlSize(.small)
                        Text("正在读取最近的邮件…")
                            .font(.system(size: 10.5))
                            .foregroundStyle(.white.opacity(0.45))
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    ScrollView(.vertical, showsIndicators: false) {
                        VStack(spacing: 2) {
                            ForEach(mail.recent) { item in
                                MailRow(item: item, unread: mail.isUnread(item), now: clock.now,
                                        copied: item.code != nil && codes.lastCopied == item.code,
                                        open: { mail.open(item) },
                                        copy: { if let code = item.code { codes.copy(code) } })
                            }
                        }
                        .padding(.bottom, 4)
                        .animation(.spring(response: 0.35, dampingFraction: 0.85), value: mail.recent.map { $0.id })
                    }
                }
            }
            .foregroundStyle(.white)
        }
    }

    private var status: String {
        let enabled = mail.accounts.filter { $0.enabled }
        if enabled.isEmpty { return "邮箱都已暂停" }
        let problems = enabled.filter { mail.statuses[$0.id]?.isProblem == true }.count
        if problems > 0 { return "\(problems) 个邮箱连接有问题" }
        return enabled.count == 1 ? enabled[0].email : "\(enabled.count) 个邮箱"
    }
}

struct MailRow: View {
    let item: MailItem
    let unread: Bool
    let now: Date
    let copied: Bool
    let open: () -> Void
    let copy: () -> Void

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
                            Spacer(minLength: 4)
                            Text(MailRow.time(item.date, now: now))
                                .font(.system(size: 9.5))
                                .monospacedDigit()
                                .foregroundStyle(.white.opacity(0.4))
                        }
                        Text(item.subject)
                            .font(.system(size: 10.5, weight: unread ? .semibold : .regular))
                            .foregroundStyle(.white.opacity(unread ? 0.9 : 0.6))
                            .lineLimit(1)
                    }
                }
                .padding(.horizontal, 6)
                .padding(.vertical, 4)
                .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.white.opacity(unread ? 0.07 : 0.03)))
                .contentShape(Rectangle())
            }
            .buttonStyle(PressScaleStyle())
            .help("点按阅读全文")
            if let code = item.code {
                Button(action: copy) {
                    HStack(spacing: 3) {
                        Image(systemName: copied ? "checkmark" : "key.fill")
                            .font(.system(size: 8.5, weight: .bold))
                            .contentTransition(.symbolEffect(.replace))
                        Text(code)
                            .font(.system(size: 11, weight: .bold, design: .monospaced))
                    }
                    .foregroundStyle(copied ? Color.green : Color.yellow)
                    .padding(.horizontal, 8)
                    .frame(height: 24)
                    .background(Capsule().fill(Color.white.opacity(0.1)))
                }
                .buttonStyle(PressScaleStyle())
                .help("复制验证码")
                .animation(.spring(response: 0.3, dampingFraction: 0.7), value: copied)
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

/// 邮件阅读窗口：完整正文按块排版，验证码可以一键复制，正文里的网页链接用浏览器打开。
struct MailReaderView: View {
    @ObservedObject var mail: MailService
    @ObservedObject var codes: CodeCenter

    var body: some View {
        if let item = mail.reading {
            let lines = MailFormat.lines(item.body.isEmpty ? item.summary : item.body)
            let links = MailFormat.links(item.body)
            VStack(alignment: .leading, spacing: 0) {
                VStack(alignment: .leading, spacing: 6) {
                    Text(item.subject)
                        .font(.system(size: 17, weight: .bold))
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                    HStack(spacing: 6) {
                        Text(item.from)
                            .font(.system(size: 12, weight: .semibold))
                        Text("→ \(item.accountEmail)")
                            .font(.system(size: 11.5))
                            .foregroundStyle(.secondary)
                        Spacer()
                        Text(Self.fullDate.string(from: item.date))
                            .font(.system(size: 11.5))
                            .foregroundStyle(.secondary)
                    }
                    if let code = item.code {
                        HStack(spacing: 10) {
                            Image(systemName: "key.fill").foregroundStyle(.yellow)
                            Text(code)
                                .font(.system(size: 20, weight: .bold, design: .monospaced))
                                .textSelection(.enabled)
                            Button(codes.lastCopied == code ? "已复制" : "复制验证码") { codes.copy(code) }
                                .controlSize(.small)
                            Spacer()
                        }
                        .padding(10)
                        .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Color.yellow.opacity(0.12)))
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
                HStack {
                    Text(mail.isUnread(item) ? "未读" : "在岛仔里标为已读，不会改动邮箱服务器上的状态")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button("标为未读") { mail.markUnread(item) }
                        .disabled(mail.isUnread(item))
                    if let link = mail.accounts.first(where: { $0.id == item.accountID })?.provider.setupLink,
                       let url = URL(string: link.url) {
                        Button("打开网页邮箱") { NSWorkspace.shared.open(url) }
                    }
                }
                .padding(.horizontal, 22)
                .padding(.vertical, 10)
            }
            .frame(minWidth: 520, minHeight: 420)
        } else {
            Text("没有正在阅读的邮件")
                .foregroundStyle(.secondary)
                .frame(minWidth: 520, minHeight: 420)
        }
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

    init(mail: MailService, codes: CodeCenter) {
        self.mail = mail
        self.codes = codes
        cancellable = mail.$reading
            .receive(on: RunLoop.main)
            .sink { [weak self] item in
                if item != nil { self?.show() }
            }
    }

    private func show() {
        if window == nil {
            let host = NSHostingController(rootView: MailReaderView(mail: mail, codes: codes))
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
