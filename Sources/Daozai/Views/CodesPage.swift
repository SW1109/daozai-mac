import AppKit
import SwiftUI

/// 展开后的「验证码」页：最近收到的验证码，点一下复制。
struct CodesPage: View {
    @ObservedObject var codes: CodeCenter
    @ObservedObject var mail: MailService
    /// 不订阅每秒时钟，改用 15 秒周期刷新「几分钟前」时间。
    let clock: ClockService
    @ObservedObject var prefs: Preferences

    var body: some View {
        if codes.entries.isEmpty {
            VStack(spacing: 6) {
                Image(systemName: "key.viewfinder")
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(Color.ink.opacity(0.5))
                Text("还没有收到验证码")
                    .font(.system(size: 13, weight: .semibold))
                Text(sourceSummary)
                    .font(.system(size: 11))
                    .foregroundStyle(Color.ink.opacity(0.5))
                    .multilineTextAlignment(.center)
                    .lineLimit(2)
                Button("设置邮箱和短信") {
                    NotificationCenter.default.post(name: .daozaiOpenSettings, object: "codes")
                }
                .buttonStyle(.plain)
                .font(.system(size: 11, weight: .semibold))
                .padding(.horizontal, 10)
                .padding(.vertical, 4)
                .background(Capsule().fill(Color.ink.opacity(0.14)))
            }
        } else {
            TimelineView(.periodic(from: .now, by: 15)) { context in
                ScrollView(.vertical, showsIndicators: false) {
                    VStack(spacing: 6) {
                        ForEach(codes.entries.prefix(8)) { entry in
                            CodeRow(entry: entry, now: context.date, copied: codes.lastCopied == entry.code) {
                                codes.copy(entry.code)
                            }
                        }
                        Text(sourceSummary)
                            .font(.system(size: 9))
                            .foregroundStyle(Color.ink.opacity(0.35))
                            .padding(.top, 2)
                    }
                    .padding(.vertical, 4)
                }
            }
        }
    }

    private var sourceSummary: String {
        var parts: [String] = []
        let enabled = mail.accounts.filter(\.enabled)
        if enabled.isEmpty {
            parts.append("未添加邮箱")
        } else {
            let ready = enabled.filter { mail.statuses[$0.id] == .ready }.count
            parts.append("邮箱 \(ready)/\(enabled.count) 已连接")
        }
        switch codes.messagesStatus {
        case .running: parts.append("短信已开启")
        case .needsAccess: parts.append("短信需要完全磁盘访问权限")
        case .failed: parts.append("短信读取失败")
        case .off: parts.append(prefs.readMessages ? "短信启动中" : "短信未开启")
        }
        return parts.joined(separator: " · ")
    }
}

struct CodeRow: View {
    let entry: CodeEntry
    let now: Date
    let copied: Bool
    let copy: () -> Void

    var body: some View {
        let fresh = entry.isFresh(at: now)
        Button(action: copy) {
            HStack(spacing: 10) {
                Text(entry.code)
                    .font(.system(size: 17, weight: .bold, design: .monospaced))
                    .foregroundStyle(Color.ink.opacity(fresh ? 1 : 0.45))
                    .lineLimit(1)
                    .fixedSize()

                VStack(alignment: .leading, spacing: 1) {
                    Text(entry.sender)
                        .font(.system(size: 11, weight: .semibold))
                        .lineLimit(1)
                    Text("\(entry.sourceLabel) · \(Self.relative(entry.date, now: now))")
                        .font(.system(size: 10))
                        .foregroundStyle(Color.ink.opacity(0.45))
                        .lineLimit(1)
                }
                .foregroundStyle(Color.ink.opacity(fresh ? 0.85 : 0.45))

                Spacer(minLength: 0)

                Image(systemName: copied ? "checkmark" : "doc.on.doc")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(copied ? Color.green : Color.ink.opacity(0.6))
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(RoundedRectangle(cornerRadius: 9).fill(Color.ink.opacity(fresh ? 0.09 : 0.04)))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("点按复制")
    }

    static func relative(_ date: Date, now: Date) -> String {
        let seconds = max(0, now.timeIntervalSince(date))
        if seconds < 60 { return "刚刚" }
        if seconds < 3600 { return "\(Int(seconds / 60)) 分钟前" }
        if Calendar.current.isDateInToday(date) { return Formatters.time.string(from: date) }
        return Formatters.monthDayWeek.string(from: date)
    }
}
