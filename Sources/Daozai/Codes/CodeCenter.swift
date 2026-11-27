import AppKit
import Combine
import Foundation

/// 一条识别出的验证码。
struct CodeEntry: Identifiable, Equatable {
    enum Source: Equatable {
        case mail(account: String)
        case message
    }

    var id: String
    var code: String
    var source: Source
    /// 发件人 / 短信号码
    var sender: String
    var detail: String
    var date: Date

    var sourceLabel: String {
        switch source {
        case .mail: return "邮件"
        case .message: return "短信"
        }
    }

    /// 超过 15 分钟的验证码基本都失效了：界面上淡化，但不代表一定过期。
    func isFresh(at now: Date = Date()) -> Bool {
        now.timeIntervalSince(date) < 15 * 60
    }
}

/// 汇总邮件和短信里的验证码，负责复制。
@MainActor
final class CodeCenter: ObservableObject {
    @Published private(set) var entries: [CodeEntry] = []
    @Published private(set) var messagesStatus: MessagesWatcher.Status = .off
    @Published private(set) var lastCopied: String?

    /// 新到的验证码（不含启动时读到的旧消息）。
    var onNewCode: ((CodeEntry) -> Void)?

    private let messages = MessagesWatcher()
    private var cancellables = Set<AnyCancellable>()

    func start(mail: MailService, prefs: Preferences) {
        mail.onNewMail = { [weak self] item in self?.received(mail: item, isNew: true) }
        // 启动时静默读到的最近邮件也收进列表：每个邮箱只看最近 3 封，和以前一样，不把很久以前的验证码翻出来。
        mail.$recent
            .sink { [weak self] items in
                var perAccount: [String: Int] = [:]
                for item in items {
                    perAccount[item.accountID, default: 0] += 1
                    guard perAccount[item.accountID, default: 0] <= 3 else { continue }
                    self?.received(mail: item, isNew: false)
                }
            }
            .store(in: &cancellables)

        messages.onStatus = { [weak self] status in self?.messagesStatus = status }
        messages.onMessage = { [weak self] message, isNew in self?.received(message: message, isNew: isNew) }

        prefs.$readMessages
            .removeDuplicates()
            .sink { [weak self] enabled in
                guard let self else { return }
                if enabled {
                    self.messages.start()
                } else {
                    self.messages.stop()
                    self.entries.removeAll { $0.source == .message }
                }
            }
            .store(in: &cancellables)
    }

    func stop() {
        cancellables.removeAll()
        messages.stop()
    }

    func copy(_ code: String) {
        let board = NSPasteboard.general
        board.clearContents()
        // ConcealedType：让剪贴板管理工具不要记录这条内容。
        board.declareTypes([.string, NSPasteboard.PasteboardType("org.nspasteboard.ConcealedType")], owner: nil)
        board.setString(code, forType: .string)
        board.setString(code, forType: NSPasteboard.PasteboardType("org.nspasteboard.ConcealedType"))
        lastCopied = code
    }

    private func received(mail item: MailItem, isNew: Bool) {
        guard let code = item.code else { return }
        add(CodeEntry(
            id: "mail:\(item.id)",
            code: code,
            source: .mail(account: item.accountEmail),
            sender: item.from,
            detail: item.subject,
            date: item.date
        ), isNew: isNew)
    }

    private func received(message: MessagesWatcher.Message, isNew: Bool) {
        guard let code = OTP.extract(subject: "", body: message.text)?.text else { return }
        add(CodeEntry(
            id: "sms:\(message.rowID)",
            code: code,
            source: .message,
            sender: Self.messageSender(message),
            detail: message.text,
            date: message.date
        ), isNew: isNew)
    }

    private func add(_ entry: CodeEntry, isNew: Bool) {
        guard !entries.contains(where: { $0.id == entry.id }) else { return }
        entries.append(entry)
        entries.sort { $0.date > $1.date }
        if entries.count > 20 { entries.removeLast(entries.count - 20) }
        if isNew { onNewCode?(entry) }
    }

    /// 短信开头的【签名】比号码更好认，例如「【招商银行】」。
    nonisolated static func messageSender(_ message: MessagesWatcher.Message) -> String {
        let text = message.text.trimmingCharacters(in: .whitespacesAndNewlines)
        for (open, close) in [("【", "】"), ("[", "]")] {
            if text.hasPrefix(open), let end = text.firstIndex(of: Character(close)) {
                let name = text[text.index(after: text.startIndex)..<end]
                if !name.isEmpty, name.count <= 16 { return String(name) }
            }
            if text.hasSuffix(close), let start = text.lastIndex(of: Character(open)) {
                let name = text[text.index(after: start)..<text.index(before: text.endIndex)]
                if !name.isEmpty, name.count <= 16 { return String(name) }
            }
        }
        return message.sender.isEmpty ? "信息" : message.sender
    }
}
