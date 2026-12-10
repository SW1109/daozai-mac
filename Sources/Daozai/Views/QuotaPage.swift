import SwiftUI

/// 展开后的「额度」页：每个 AI 账号一行，周期额度画成圆环，余额类直接显示数字。
struct QuotaPage: View {
    @ObservedObject var quota: QuotaService
    /// 不订阅每秒心跳：改用 30 秒周期刷新相对时间，降低展开态重绘开销。
    let clock: ClockService

    var body: some View {
        let accounts = quota.visibleAccounts
        if accounts.isEmpty {
            VStack(spacing: 8) {
                Image(systemName: "gauge.with.dots.needle.50percent")
                    .font(.system(size: 22))
                    .foregroundStyle(Color.ink.opacity(0.5))
                Text("还没有连接 AI 额度")
                    .font(.system(size: 12, weight: .semibold))
                Button("去设置添加") {
                    NotificationCenter.default.post(name: .daozaiOpenSettings, object: "quota")
                }
                .buttonStyle(.plain)
                .font(.system(size: 11, weight: .semibold))
                .padding(.horizontal, 10)
                .padding(.vertical, 4)
                .background(Capsule().fill(Color.ink.opacity(0.14)))
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            VStack(spacing: 4) {
                HStack {
                    Text("AI 额度")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(Color.ink.opacity(0.6))
                    Spacer()
                    if !quota.refreshing.isEmpty {
                        ProgressView().controlSize(.mini)
                    }
                    Button {
                        quota.refreshAll()
                    } label: {
                        Image(systemName: "arrow.clockwise")
                            .font(.system(size: 10, weight: .bold))
                            .frame(width: 20, height: 18)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(Color.ink.opacity(0.6))
                    .help("全部刷新")
                }
                TimelineView(.periodic(from: .now, by: 30)) { context in
                    ScrollView(.vertical, showsIndicators: false) {
                        VStack(spacing: 5) {
                            ForEach(accounts) { account in
                                QuotaRow(
                                    account: account,
                                    snapshot: quota.snapshots[account.id],
                                    error: quota.errors[account.id],
                                    busy: quota.refreshing.contains(account.id),
                                    expanded: quota.expandedID == account.id,
                                    now: context.date,
                                    onToggleExpand: {
                                        withAnimation(.easeInOut(duration: 0.18)) {
                                            quota.expandedID = quota.expandedID == account.id ? nil : account.id
                                        }
                                    },
                                    onRefresh: {
                                        quota.refresh(account.id)
                                    }
                                )
                            }
                        }
                    }
                }
            }
        }
    }
}

struct QuotaRow: View {
    let account: QuotaAccount
    let snapshot: QuotaSnapshot?
    let error: String?
    let busy: Bool
    let expanded: Bool
    let now: Date
    let onToggleExpand: () -> Void
    let onRefresh: () -> Void

    private var tint: Color {
        let c = account.displayTint
        return Color(red: c.0, green: c.1, blue: c.2)
    }

    private var hasDetails: Bool {
        guard let snapshot else { return false }
        return !snapshot.extra.isEmpty || snapshot.balances.count > 1 || (snapshot.note != nil && (!snapshot.windows.isEmpty || !snapshot.balances.isEmpty))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                Circle().fill(tint).frame(width: 7, height: 7)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 5) {
                        Text(account.alias)
                            .font(.system(size: 12, weight: .semibold))
                            .lineLimit(1)
                        if let plan = snapshot?.plan, !plan.isEmpty {
                            Text(plan)
                                .font(.system(size: 9, weight: .semibold))
                                .padding(.horizontal, 5)
                                .padding(.vertical, 1)
                                .background(Capsule().fill(Color.ink.opacity(0.12)))
                                .lineLimit(1)
                        }
                    }
                    Text(detail)
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(error != nil ? Color.orange : Color.ink.opacity(0.5))
                        .lineLimit(error == nil ? 1 : 2)
                        .help(detail)
                }
                Spacer(minLength: 4)
                if let snapshot {
                    if !snapshot.windows.isEmpty {
                        HStack(spacing: 6) {
                            ForEach(snapshot.rings) { window in
                                QuotaRing(window: window, tint: tint)
                            }
                        }
                    } else if let balance = snapshot.balances.first {
                        Text(balance.text)
                            .font(.system(size: 14, weight: .bold, design: .rounded))
                            .monospacedDigit()
                            .lineLimit(1)
                    }
                } else if busy {
                    ProgressView().controlSize(.small)
                }
                if error != nil && !busy {
                    Button {
                        onRefresh()
                    } label: {
                        Text("重试")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(Color.orange)
                            .padding(.horizontal, 7)
                            .frame(height: 20)
                            .background(Capsule().fill(Color.orange.opacity(0.16)))
                    }
                    .buttonStyle(PressScaleStyle())
                    .help("仅重新查询该账号")
                }
                if hasDetails {
                    Image(systemName: expanded ? "chevron.up" : "chevron.down")
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(Color.ink.opacity(0.4))
                }
            }
            .contentShape(Rectangle())
            .onTapGesture {
                if hasDetails { onToggleExpand() }
            }

            if expanded, let snapshot {
                VStack(alignment: .leading, spacing: 3) {
                    ForEach(snapshot.extra) { item in
                        HStack {
                            Text(item.label)
                                .lineLimit(1)
                            Spacer(minLength: 6)
                            Text(item.valueText)
                                .monospacedDigit()
                        }
                        .font(.system(size: 10))
                        .foregroundStyle(Color.ink.opacity(0.68))
                    }
                    ForEach(Array(snapshot.balances.dropFirst())) { item in
                        HStack {
                            Text(item.label)
                                .lineLimit(1)
                            Spacer(minLength: 6)
                            Text(item.text)
                                .monospacedDigit()
                        }
                        .font(.system(size: 10))
                        .foregroundStyle(Color.ink.opacity(0.68))
                    }
                    if let note = snapshot.note, !note.isEmpty {
                        Text(note)
                            .font(.system(size: 10))
                            .foregroundStyle(Color.ink.opacity(0.55))
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .padding(.leading, 15)
                .padding(.top, 2)
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .background(RoundedRectangle(cornerRadius: 9).fill(Color.ink.opacity(0.06)))
        .opacity(error != nil && snapshot != nil ? 0.75 : 1)
        .contextMenu {
            Button("立即刷新") { onRefresh() }
            Button("管理额度设置…") {
                NotificationCenter.default.post(name: .daozaiOpenSettings, object: "quota")
            }
        }
    }

    private var detail: String {
        if let error {
            guard let snapshot else { return error }
            return error + " · 上次数据 " + QuotaRow.ago(snapshot.at, now: now)
        }
        guard let snapshot else { return busy ? "正在读取…" : "等待刷新" }
        var parts: [String] = []
        if let reset = snapshot.rings.compactMap({ $0.reset }).min(), let text = QuotaFormat.reset(reset, now: now) {
            parts.append(text)
        } else if snapshot.windows.isEmpty, snapshot.balances.count > 1 {
            parts.append(snapshot.balances.dropFirst().prefix(2).map { "\($0.label) \($0.text)" }.joined(separator: " · "))
        } else if let note = snapshot.note {
            parts.append(note)
        }
        parts.append("更新于 " + QuotaRow.ago(snapshot.at, now: now))
        return parts.joined(separator: " · ")
    }

    static func ago(_ date: Date, now: Date) -> String {
        let seconds = now.timeIntervalSince(date)
        if seconds < 60 { return "刚刚" }
        if seconds < 3600 { return "\(Int(seconds / 60)) 分钟前" }
        if seconds < 86400 { return "\(Int(seconds / 3600)) 小时前" }
        return "\(Int(seconds / 86400)) 天前"
    }
}

/// 剩余百分比圆环，下方是周期名称。
struct QuotaRing: View {
    let window: QuotaWindow
    let tint: Color

    private var color: Color {
        if window.remaining < 10 { return .red }
        if window.remaining < 30 { return .orange }
        return tint
    }

    var body: some View {
        VStack(spacing: 1) {
            ZStack {
                Circle().stroke(Color.ink.opacity(0.12), lineWidth: 3)
                Circle()
                    .trim(from: 0, to: CGFloat(min(max(window.remaining / 100, 0), 1)))
                    .stroke(color, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                Text(window.amount == nil ? window.valueText.replacingOccurrences(of: "%", with: "") : "\(Int(window.remaining.rounded()))")
                    .font(.system(size: 9, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .minimumScaleFactor(0.6)
            }
            .frame(width: 26, height: 26)
            Text(window.label)
                .font(.system(size: 8, weight: .semibold))
                .foregroundStyle(Color.ink.opacity(0.5))
                .lineLimit(1)
                .frame(maxWidth: 44)
        }
        .help(window.amount.map { "\(window.label)：剩余 \($0.full)" } ?? "\(window.label)：剩余 \(window.valueText)")
    }
}
