import SwiftUI

/// 展开后的「专注」页：番茄计时环 + 剩余时间 + 专注 / 休息切换、开始暂停、重置。
struct FocusPage: View {
    @ObservedObject var focus: FocusTimer

    static let focusTop = Color(red: 1.0, green: 0.42, blue: 0.47)
    static let focusBottom = Color(red: 0.86, green: 0.2, blue: 0.3)
    static let rest = Color(red: 0.45, green: 0.86, blue: 0.62)

    private var resting: Bool { focus.phase == .rest }
    private var tint: Color { resting ? Self.rest : Self.focusTop }

    var body: some View {
        HStack(spacing: 22) {
            ring
            VStack(alignment: .leading, spacing: 7) {
                Text(focus.clockText)
                    .font(.system(size: 38, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(resting ? Self.rest : Color.ink)
                    .contentTransition(.numericText(countsDown: true))
                    .animation(.easeOut(duration: 0.25), value: focus.clockText)
                Text(status)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(Color.ink.opacity(0.55))
                    .lineLimit(1)
                    .contentTransition(.opacity)
                HStack(spacing: 8) {
                    phaseButton(.focus)
                    phaseButton(.rest)
                    Button {
                        withAnimation(.spring(response: 0.3, dampingFraction: 0.7)) { focus.toggle() }
                    } label: {
                        Image(systemName: focus.running ? "pause.fill" : "play.fill")
                            .font(.system(size: 13, weight: .bold))
                            .contentTransition(.symbolEffect(.replace))
                            .frame(width: 34, height: 26)
                            .foregroundStyle(Color.white)
                            .background(Capsule().fill(Self.focusBottom))
                    }
                    .buttonStyle(PressScaleStyle())
                    .help(focus.running ? "暂停" : "开始")
                    Button {
                        withAnimation(.spring(response: 0.55, dampingFraction: 0.75)) { focus.reset() }
                    } label: {
                        Image(systemName: "arrow.counterclockwise")
                            .font(.system(size: 11, weight: .bold))
                            .rotationEffect(.degrees(Double(focus.resetSpins) * -360))
                            .frame(width: 26, height: 26)
                            .background(Circle().fill(Color.ink.opacity(0.1)))
                    }
                    .buttonStyle(PressScaleStyle())
                    .help("重置")
                }
                if !focus.running && focus.phase == .focus {
                    HStack(spacing: 5) {
                        ForEach(FocusTimer.focusPresets, id: \.self) { minutes in
                            presetChip(minutes)
                        }
                    }
                    .transition(.opacity)
                } else if focus.running || focus.remaining < focus.duration(focus.phase) - 0.5 {
                    HStack(spacing: 8) {
                        Button {
                            withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) { focus.extend(minutes: 5) }
                        } label: {
                            Label("+5 分钟", systemImage: "plus.circle")
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(tint)
                                .padding(.horizontal, 8)
                                .frame(height: 20)
                                .background(Capsule().fill(tint.opacity(0.16)))
                        }
                        .buttonStyle(PressScaleStyle())
                        .help("延长当前阶段 5 分钟")
                        Text(focus.completedToday > 0 ? "今天已专注 \(focus.completedToday) 次" : "点击可随时延长时间")
                            .font(.system(size: 10))
                            .foregroundStyle(Color.ink.opacity(0.4))
                    }
                }
                if !focus.running && focus.phase == .focus {
                    Text(focus.completedToday > 0 ? "今天已专注 \(focus.completedToday) 次" : "每次专注 \(focus.focusMinutes) 分钟，休息 \(focus.restMinutes) 分钟")
                        .font(.system(size: 10))
                        .foregroundStyle(Color.ink.opacity(0.4))
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.leading, 8)
    }

    private func presetChip(_ minutes: Int) -> some View {
        let active = focus.focusMinutes == minutes
        return Button {
            withAnimation(.spring(response: 0.25, dampingFraction: 0.8)) { focus.applyFocusPreset(minutes) }
        } label: {
            Text("\(minutes)分")
                .font(.system(size: 10, weight: .semibold))
                .monospacedDigit()
                .foregroundStyle(active ? Color.white : Color.ink.opacity(0.65))
                .padding(.horizontal, 8)
                .frame(height: 20)
                .background(Capsule().fill(active ? Self.focusBottom : Color.ink.opacity(0.08)))
        }
        .buttonStyle(PressScaleStyle())
    }

    private var status: String {
        if let end = focus.endsAtText { return "\(focus.phase.label)中 · 预计 \(end) 结束" }
        if focus.remaining < focus.duration(focus.phase) - 0.5 { return "\(focus.phase.label)已暂停" }
        return resting ? "专注完成，休息一下" : "准备好就开始吧"
    }

    private var ring: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 20.0, paused: !focus.running || Motion.reduced)) { context in
            let t = context.date.timeIntervalSinceReferenceDate
            let breathe = focus.running ? 0.5 + 0.5 * sin(t * 2.2) : 0
            ZStack {
                Circle()
                    .fill(tint.opacity(0.10 + 0.10 * breathe))
                    .blur(radius: 12)
                    .scaleEffect(1.05 + 0.06 * breathe)
                Circle()
                    .stroke(resting ? Self.rest.opacity(0.18) : Color(red: 0.23, green: 0.09, blue: 0.1), lineWidth: 7)
                Circle()
                    .trim(from: 0, to: CGFloat(focus.progress))
                    .stroke(
                        LinearGradient(colors: resting ? [Self.rest, Self.rest.opacity(0.75)] : [Self.focusTop, Self.focusBottom],
                                       startPoint: .top, endPoint: .bottom),
                        style: StrokeStyle(lineWidth: 7, lineCap: .round)
                    )
                    .rotationEffect(.degrees(-90))
                    .animation(.linear(duration: 0.5), value: focus.progress)
                Image(systemName: resting ? "cup.and.saucer.fill" : "timer")
                    .font(.system(size: 24, weight: .semibold))
                    .foregroundStyle(resting ? Self.rest : Color.ink)
                    .contentTransition(.symbolEffect(.replace))
                    .symbolEffect(.pulse, isActive: focus.running && !Motion.reduced)
            }
        }
        .frame(width: 84, height: 84)
        .animation(.easeInOut(duration: 0.4), value: resting)
    }

    private func phaseButton(_ phase: FocusTimer.Phase) -> some View {
        let selected = focus.phase == phase
        let accent = phase == .focus ? Self.focusTop : Self.rest
        return Button {
            withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) { focus.select(phase) }
        } label: {
            Text(phase.label)
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(selected ? accent : Color.ink.opacity(0.75))
                .padding(.horizontal, 12)
                .frame(height: 26)
                .background(Capsule().fill(selected ? accent.opacity(0.22) : Color.ink.opacity(0.08)))
        }
        .buttonStyle(PressScaleStyle())
    }
}
