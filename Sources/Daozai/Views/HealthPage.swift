import SwiftUI

/// 展开后的「健康」页：喝水 / 久坐两屏同一套版式（大数字、状态行、进度条、主按钮、右侧环）。
struct HealthPage: View {
    @ObservedObject var health: HealthService
    @ObservedObject var clock: ClockService
    let focusing: Bool

    static let blue = Color(red: 0.25, green: 0.62, blue: 1.0)
    static let blueDeep = Color(red: 0.08, green: 0.36, blue: 0.68)
    static let green = Color(red: 0.32, green: 0.82, blue: 0.52)
    static let greenDeep = Color(red: 0.1, green: 0.36, blue: 0.22)

    private var accent: Color { health.showSit ? Self.green : Self.blue }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            header
            ZStack {
                if health.showSit {
                    sitBody.transition(.opacity.combined(with: .offset(x: 16)))
                } else {
                    waterBody.transition(.opacity.combined(with: .offset(x: -16)))
                }
            }
            .animation(Motion.page, value: health.showSit)
        }
    }

    // MARK: - 顶部

    private var header: some View {
        HStack(spacing: 6) {
            HStack(spacing: 1) {
                Text("健康").foregroundStyle(Color.ink)
                Text("提醒").foregroundStyle(accent)
            }
            .font(.system(size: 13, weight: .bold))
            .animation(.easeInOut(duration: 0.25), value: health.showSit)
            HStack(spacing: 0) {
                tab(false, "drop.fill")
                tab(true, "chair.fill")
            }
            .padding(2)
            .background(Capsule().fill(Color.ink.opacity(0.08)))
            Spacer()
            Text(health.showSit ? (health.sitRemind ? "久坐提醒" : "久坐提醒已关") : (health.waterRemind ? "喝水提醒" : "喝水提醒已关"))
                .font(.system(size: 10))
                .foregroundStyle(Color.ink.opacity(0.45))
            SettingsSwitch(isOn: health.showSit ? $health.sitRemind : $health.waterRemind)
                .scaleEffect(0.85)
            Button {
                NotificationCenter.default.post(name: .daozaiOpenSettings, object: "focus")
            } label: {
                Image(systemName: "slider.horizontal.3")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(Color.ink.opacity(0.5))
                    .frame(width: 22, height: 20)
                    .contentShape(Rectangle())
            }
            .buttonStyle(PressScaleStyle())
            .help("健康提醒设置")
        }
    }

    private func tab(_ sit: Bool, _ symbol: String) -> some View {
        let selected = health.showSit == sit
        let color = sit ? Self.green : Self.blue
        return Button {
            withAnimation(Motion.page) { health.showSit = sit }
        } label: {
            Image(systemName: symbol)
                .font(.system(size: 9.5, weight: .semibold))
                .foregroundStyle(selected ? color : Color.ink.opacity(0.45))
                .frame(width: 24, height: 16)
                .background(Capsule().fill(selected ? color.opacity(0.25) : Color.clear))
        }
        .buttonStyle(PressScaleStyle())
        .help(sit ? "久坐" : "喝水")
    }

    // MARK: - 喝水

    private var waterBody: some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 5) {
                if health.waterPending {
                    Text("待喝水")
                        .font(.system(size: 24, weight: .bold))
                        .foregroundStyle(Self.blue)
                } else {
                    HStack(alignment: .firstTextBaseline, spacing: 5) {
                        Text(String(format: "%.1f", Double(health.drunk) / 1000))
                            .font(.system(size: 30, weight: .bold, design: .rounded))
                            .monospacedDigit()
                            .contentTransition(.numericText())
                            .animation(.spring(response: 0.4, dampingFraction: 0.7), value: health.drunk)
                        Text(String(format: "/ %.1f L", Double(health.waterGoal) / 1000))
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(Color.ink.opacity(0.5))
                    }
                }
                HStack(spacing: 0) {
                    Text("今天 · ").foregroundStyle(Color.ink.opacity(0.5))
                    Text("\(Int(health.percent.rounded()))%").foregroundStyle(Self.blue).fontWeight(.bold)
                    Text(waterTail).foregroundStyle(Color.ink.opacity(0.5))
                }
                .font(.system(size: 10.5))
                .lineLimit(1)
                bar(health.percent / 100, color: Self.blue)
                HStack(spacing: 10) {
                    Button {
                        withAnimation(.spring(response: 0.35, dampingFraction: 0.65)) { health.drink() }
                    } label: {
                        Label("喝一口", systemImage: "drop.fill")
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundStyle(Color(red: 0.86, green: 0.93, blue: 1))
                            .padding(.horizontal, 11)
                            .frame(height: 26)
                            .background(Capsule().fill(Self.blueDeep))
                    }
                    .buttonStyle(PressScaleStyle())
                    .help("记录 \(health.serving) ml")
                    if health.lastDrink != nil {
                        Button("撤销") {
                            withAnimation(.spring(response: 0.35, dampingFraction: 0.8)) { health.undoDrink() }
                        }
                        .buttonStyle(.plain)
                        .font(.system(size: 10.5))
                        .foregroundStyle(Color.ink.opacity(0.5))
                        .transition(.opacity)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            Button {
                withAnimation(.spring(response: 0.45, dampingFraction: 0.82)) { health.showChart.toggle() }
            } label: {
                ZStack {
                    if health.showChart {
                        WaterChart(hours: health.hours, current: Calendar.current.component(.hour, from: clock.now))
                            .transition(.opacity.combined(with: .scale(scale: 0.6, anchor: .bottom)))
                    } else {
                        GapRing(progress: health.percent / 100, color: Self.blue, track: Color(red: 0.07, green: 0.18, blue: 0.3)) {
                            VStack(spacing: 0) {
                                Text("\(Int(health.percent.rounded()))")
                                    .font(.system(size: 22, weight: .bold, design: .rounded))
                                    .monospacedDigit()
                                    .contentTransition(.numericText())
                                HStack(spacing: 1) {
                                    Image(systemName: "drop.fill").font(.system(size: 7)).foregroundStyle(.cyan)
                                    Text("%").font(.system(size: 9.5, weight: .semibold)).foregroundStyle(Color.ink.opacity(0.8))
                                }
                            }
                        }
                        .transition(.opacity.combined(with: .scale(scale: 0.85)))
                    }
                }
                .frame(width: 128, height: 80)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(health.showChart ? "点按看今日进度" : "点按看每小时喝了多少")
        }
    }

    private var waterTail: String {
        if health.waterPending { return " · 待确认" }
        if health.percent >= 100 { return " · 已达标" }
        if health.waterRemind && health.inLunch(clock.now) { return " · 午休中" }
        if health.waterRemind && health.remindWindow(clock.now) { return " · 下次 \(Formatters.time.string(from: health.nextWater))" }
        return ""
    }

    // MARK: - 久坐

    private var sitBody: some View {
        let left = max(0, Int(ceil(health.sitDue.timeIntervalSince(clock.now) / 60)))
        let counting = health.sitRemind && !health.sitPending && left > 0
        return HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 5) {
                if health.sitRemind && health.sitPending {
                    Text("待活动")
                        .font(.system(size: 24, weight: .bold))
                        .foregroundStyle(Self.green)
                } else if counting {
                    HStack(alignment: .firstTextBaseline, spacing: 5) {
                        Text("\(left)")
                            .font(.system(size: 30, weight: .bold, design: .rounded))
                            .monospacedDigit()
                            .contentTransition(.numericText(countsDown: true))
                            .animation(.easeOut(duration: 0.3), value: left)
                        Text("分钟后提醒")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(Color.ink.opacity(0.5))
                    }
                } else {
                    Text(health.sitRemind ? "等待提醒" : "已关闭")
                        .font(.system(size: 24, weight: .bold))
                        .foregroundStyle(Color.ink.opacity(0.5))
                }
                HStack(spacing: 0) {
                    if counting {
                        Text("已坐 ").foregroundStyle(Color.ink.opacity(0.5))
                        Text("\(health.satMinutes) 分钟").foregroundStyle(Self.green).fontWeight(.bold)
                        Text(" · ").foregroundStyle(Color.ink.opacity(0.5))
                    }
                    Text(sitTail(counting: counting)).foregroundStyle(Color.ink.opacity(0.5))
                }
                .font(.system(size: 10.5))
                .lineLimit(1)
                bar(health.sitRemind ? health.sitProgress : 0, color: Self.green)
                Button {
                    withAnimation(.spring(response: 0.35, dampingFraction: 0.65)) { health.stoodUp() }
                } label: {
                    Label("起身了", systemImage: "figure.walk")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(Color(red: 0.86, green: 0.96, blue: 0.89))
                        .padding(.horizontal, 11)
                        .frame(height: 26)
                        .background(Capsule().fill(Self.greenDeep))
                }
                .buttonStyle(PressScaleStyle())
                .help("确认已起身，重新计时")
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            GapRing(progress: health.sitRemind ? health.sitProgress : 0, color: health.sitRemind ? Self.green : Color.gray,
                    track: Color(red: 0.06, green: 0.19, blue: 0.12)) {
                VStack(spacing: 2) {
                    Image(systemName: health.sitPending ? "figure.walk" : "chair.fill")
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundStyle(!health.sitRemind ? Color.gray : (health.sitPending ? Self.green : Color.ink))
                        .contentTransition(.symbolEffect(.replace))
                        .symbolEffect(.bounce, value: health.sitPending)
                    Text(!health.sitRemind ? "已关" : (health.sitPending ? "动一动" : "坐着"))
                        .font(.system(size: 9.5, weight: .semibold))
                        .foregroundStyle(Color.ink.opacity(0.75))
                }
            }
            .frame(width: 128, height: 80)
        }
    }

    private func sitTail(counting: Bool) -> String {
        if !health.sitRemind { return "久坐提醒已关闭" }
        if health.sitPending { return "确认提醒或起身后重新计时" }
        if health.inLunch(clock.now) { return "午休中不提醒" }
        if !health.remindWindow(clock.now) { return String(format: "%02d:00–%02d:00 外不提醒", health.startHour, health.endHour) }
        if !counting && focusing { return "专注结束后再提醒" }
        return "\(Formatters.time.string(from: health.sitDue)) 提醒"
    }

    private func bar(_ value: Double, color: Color) -> some View {
        GeometryReader { proxy in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.ink.opacity(0.1))
                Capsule().fill(color)
                    .frame(width: value > 0 ? max(4, proxy.size.width * CGFloat(min(max(value, 0), 1))) : 0)
            }
        }
        .frame(width: 150, height: 3.5)
        .animation(.spring(response: 0.5, dampingFraction: 0.8), value: value)
    }
}

/// 底部留缺口的进度环（约 276°），和岛仔的 progress_ring 一样。
struct GapRing<Center: View>: View {
    let progress: Double
    let color: Color
    let track: Color
    let center: Center

    init(progress: Double, color: Color, track: Color, @ViewBuilder center: () -> Center) {
        self.progress = progress
        self.color = color
        self.track = track
        self.center = center()
    }

    private let sweep = 276.0 / 360.0

    var body: some View {
        ZStack {
            // 只旋转圆环，让缺口朝下；中间的内容保持正向。
            ZStack {
                Circle()
                    .trim(from: 0, to: sweep)
                    .stroke(track, style: StrokeStyle(lineWidth: 6, lineCap: .round))
                Circle()
                    .trim(from: 0, to: sweep * min(max(progress, 0.001), 1))
                    .stroke(color, style: StrokeStyle(lineWidth: 6, lineCap: .round))
                    .animation(.spring(response: 0.6, dampingFraction: 0.8), value: progress)
            }
            .rotationEffect(.degrees(132))
            center
        }
        .frame(width: 70, height: 70)
    }
}

/// 今天每小时喝了多少：12 根柱子，从当前时间往前。
struct WaterChart: View {
    let hours: [Int]
    let current: Int

    var body: some View {
        let first = min(max(current - 8, 0), 12)
        let peak = max(hours.max() ?? 0, 500)
        let scale = peak > 500 ? (Double(peak) / 250).rounded(.up) * 250 : 500
        HStack(alignment: .bottom, spacing: 3.8) {
            ForEach(0..<12, id: \.self) { i in
                let hour = first + i
                let value = hours.indices.contains(hour) ? hours[hour] : 0
                VStack(spacing: 2) {
                    ZStack(alignment: .bottom) {
                        Capsule().fill(Color.ink.opacity(0.07))
                        if value > 0 {
                            Capsule()
                                .fill(hour == current ? HealthPage.blue : Color(red: 0.16, green: 0.47, blue: 0.75))
                                .frame(height: max(5.6, 52 * CGFloat(Double(value) / scale)))
                        }
                    }
                    .frame(width: 5.6, height: 52)
                    Text(hour % 3 == 0 ? String(format: "%02d", hour) : " ")
                        .font(.system(size: 7.5))
                        .foregroundStyle(Color.ink.opacity(0.45))
                        .fixedSize()
                }
            }
        }
    }
}
