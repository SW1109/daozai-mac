import Combine
import Foundation
import SwiftUI

/// 时光岛状态中心（不使用 @State，统一通过 ObservableObject 持有预览时刻与漫游状态）。
@MainActor
final class TimelineState: ObservableObject {
    @Published var selectedMinutes: Double
    @Published private(set) var isRoaming = false
    private var roamTimer: Timer?

    init(now: Date = Date()) {
        selectedMinutes = Self.minutesOfDay(from: now)
    }

    static func clampMinutes(_ value: Double) -> Double {
        min(max(value, 0), 1440)
    }

    static func minutesOfDay(from date: Date) -> Double {
        let comps = Calendar.current.dateComponents([.hour, .minute], from: date)
        return clampMinutes(Double((comps.hour ?? 0) * 60 + (comps.minute ?? 0)))
    }

    static func formattedClock(_ minutes: Double) -> String {
        let total = Int(clampMinutes(minutes).rounded()) % 1440
        return String(format: "%02d:%02d", total / 60, total % 60)
    }

    static func dayPeriod(for minutes: Double) -> String {
        let hour = Int(clampMinutes(minutes)) / 60 % 24
        switch hour {
        case 0..<5: return "深夜"
        case 5..<8: return "清晨"
        case 8..<12: return "上午"
        case 12..<14: return "正午"
        case 14..<17: return "午后"
        case 17..<19: return "傍晚"
        case 19..<22: return "夜晚"
        default: return "深夜"
        }
    }

    func setMinutes(_ value: Double) {
        selectedMinutes = Self.clampMinutes(value)
    }

    func resetToNow(at date: Date = Date()) {
        stopRoam()
        selectedMinutes = Self.minutesOfDay(from: date)
    }

    func toggleRoam() {
        if isRoaming {
            stopRoam()
        } else {
            isRoaming = true
            let timer = Timer(timeInterval: 1.0 / 30.0, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    let next = self.selectedMinutes + 4.5
                    self.selectedMinutes = next >= 1440 ? 0 : next
                }
            }
            RunLoop.main.add(timer, forMode: .common)
            roamTimer = timer
        }
    }

    func stopRoam() {
        roamTimer?.invalidate()
        roamTimer = nil
        if isRoaming { isRoaming = false }
    }
}

/// 展开后的「时光岛」页面：拖动 24 小时时间轴实时预览晴雨昼夜天空、当日日程与待办提醒。
struct TimelinePage: View {
    @ObservedObject var state: TimelineState
    @ObservedObject var weather: WeatherService
    @ObservedObject var calendar: CalendarService
    @ObservedObject var todos: TodoStore
    let clock: ClockService
    let onSelectPage: (IslandPage) -> Void

    private var todayKey: String { DayKey.string(clock.now) }
    private var todayEvents: [AgendaEvent] {
        let key = todayKey
        let fromMonth = calendar.monthEvents[key] ?? []
        let fromRecent = calendar.events.filter { Calendar.current.isDate($0.start, inSameDayAs: clock.now) }
        var seen = Set<String>()
        return (fromMonth + fromRecent).filter { seen.insert($0.id).inserted }.sorted { $0.start < $1.start }
    }

    private var todayTimedTodos: [(item: TodoItem, minutes: Double)] {
        todos.items.compactMap { item in
            guard item.scheduled(on: todayKey), let due = item.due, due.count >= 16 else { return nil }
            let hhmm = String(due.dropFirst(11).prefix(5))
            let parts = hhmm.split(separator: ":")
            guard parts.count == 2, let h = Int(parts[0]), let m = Int(parts[1]) else { return nil }
            return (item, Double(h * 60 + m))
        }.sorted { $0.minutes < $1.minutes }
    }

    private var previewDate: Date {
        let start = Calendar.current.startOfDay(for: clock.now)
        return start.addingTimeInterval(state.selectedMinutes * 60)
    }

    private var activeEvents: [AgendaEvent] {
        let p = previewDate
        let ongoing = todayEvents.filter { !$0.isAllDay && $0.start <= p && p < $0.end }
        if !ongoing.isEmpty { return Array(ongoing.prefix(2)) }
        let upcoming = todayEvents.filter { !$0.isAllDay && $0.start >= p }
        if !upcoming.isEmpty { return Array(upcoming.prefix(2)) }
        return Array(todayEvents.filter(\.isAllDay).prefix(2))
    }

    private var nearbyTodos: [(item: TodoItem, minutes: Double)] {
        let m = state.selectedMinutes
        let hits = todayTimedTodos.filter { abs($0.minutes - m) <= 90 }
        return Array((hits.isEmpty ? todayTimedTodos.filter { $0.minutes >= m } : hits).prefix(2))
    }

    var body: some View {
        ZStack {
            TimelineSkyCanvas(minutes: state.selectedMinutes, weatherCode: weather.snapshot?.code ?? 0)
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .strokeBorder(Color.white.opacity(0.14), lineWidth: 0.7)
                )

            VStack(spacing: 10) {
                headerRow
                previewCards
                Spacer(minLength: 0)
                timelineSlider
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
        }
        .onDisappear { state.stopRoam() }
    }

    private var headerRow: some View {
        HStack(spacing: 8) {
            Text(TimelineState.formattedClock(state.selectedMinutes))
                .font(.system(size: 26, weight: .bold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(Color.white)
                .shadow(color: .black.opacity(0.3), radius: 2, y: 1)
            Text(TimelineState.dayPeriod(for: state.selectedMinutes))
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(Color.white.opacity(0.88))
                .padding(.horizontal, 7)
                .padding(.vertical, 2)
                .background(Capsule().fill(Color.black.opacity(0.24)))

            if let snap = weather.snapshot {
                HStack(spacing: 4) {
                    Image(systemName: Self.weatherSymbol(code: snap.code, isDay: isDayAt(state.selectedMinutes)))
                        .font(.system(size: 11))
                    Text("\(Int(snap.temp.rounded()))° · \(WMO.describe(snap.code))")
                        .font(.system(size: 11, weight: .medium))
                        .lineLimit(1)
                }
                .foregroundStyle(Color.white.opacity(0.9))
                .padding(.horizontal, 7)
                .padding(.vertical, 2)
                .background(Capsule().fill(Color.black.opacity(0.2)))
            }

            Spacer(minLength: 4)

            Button {
                state.toggleRoam()
            } label: {
                Label(state.isRoaming ? "停止" : "漫游", systemImage: state.isRoaming ? "pause.fill" : "play.fill")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(Color.white)
                    .padding(.horizontal, 9)
                    .frame(height: 22)
                    .background(Capsule().fill(state.isRoaming ? Color.orange.opacity(0.75) : Color.white.opacity(0.22)))
                    .contentShape(Rectangle())
            }
            .buttonStyle(PressScaleStyle())

            Button("现在") {
                withAnimation(.easeOut(duration: 0.25)) { state.resetToNow(at: clock.now) }
            }
            .buttonStyle(.plain)
            .font(.system(size: 10.5, weight: .semibold))
            .foregroundStyle(Color.white.opacity(0.9))
            .padding(.horizontal, 8)
            .frame(height: 22)
            .background(Capsule().fill(Color.black.opacity(0.24)))
            .contentShape(Rectangle())
        }
    }

    private var previewCards: some View {
        HStack(spacing: 8) {
            Button { onSelectPage(.agenda) } label: {
                VStack(alignment: .leading, spacing: 4) {
                    Label("日程联动", systemImage: "calendar")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(Color.white.opacity(0.72))
                    if let first = activeEvents.first {
                        Text(first.title)
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(Color.white)
                            .lineLimit(1)
                        Text(first.isAllDay ? "全天日程" : MonthGrid.timeText(first, on: clock.now))
                            .font(.system(size: 10))
                            .foregroundStyle(Color.white.opacity(0.78))
                            .monospacedDigit()
                            .lineLimit(1)
                    } else {
                        Text("此时刻没有日程")
                            .font(.system(size: 11.5))
                            .foregroundStyle(Color.white.opacity(0.68))
                        Text("点击打开完整月历")
                            .font(.system(size: 9.5))
                            .foregroundStyle(Color.white.opacity(0.5))
                    }
                }
                .padding(9)
                .frame(maxWidth: .infinity, maxHeight: 62, alignment: .topLeading)
                .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.black.opacity(0.28)))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            Button { onSelectPage(.todo) } label: {
                VStack(alignment: .leading, spacing: 4) {
                    Label("待办提醒", systemImage: "checklist")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(Color.white.opacity(0.72))
                    if let first = nearbyTodos.first {
                        Text(first.item.text)
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(Color.white)
                            .lineLimit(1)
                        Text("提醒 \(TimelineState.formattedClock(first.minutes))\(first.item.done(for: todayKey) ? " · 已完成" : "")")
                            .font(.system(size: 10))
                            .foregroundStyle(Color.white.opacity(0.78))
                            .monospacedDigit()
                            .lineLimit(1)
                    } else {
                        Text("此时刻没有提醒")
                            .font(.system(size: 11.5))
                            .foregroundStyle(Color.white.opacity(0.68))
                        Text("点击查看全部待办")
                            .font(.system(size: 9.5))
                            .foregroundStyle(Color.white.opacity(0.5))
                    }
                }
                .padding(9)
                .frame(maxWidth: .infinity, maxHeight: 62, alignment: .topLeading)
                .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.black.opacity(0.28)))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
    }

    private var timelineSlider: some View {
        VStack(spacing: 4) {
            GeometryReader { proxy in
                let width = max(proxy.size.width, 1)
                let currentFrac = TimelineState.minutesOfDay(from: clock.now) / 1440
                let selectedFrac = state.selectedMinutes / 1440

                ZStack(alignment: .leading) {
                    Capsule().fill(Color.white.opacity(0.2)).frame(height: 6)

                    // 今日非全天日程色带
                    ForEach(todayEvents.filter { !$0.isAllDay }) { event in
                        let startM = TimelineState.minutesOfDay(from: event.start)
                        let endM = max(startM + 20, TimelineState.minutesOfDay(from: event.end))
                        Capsule()
                            .fill(event.color.opacity(0.85))
                            .frame(width: max(6, width * CGFloat((min(endM, 1440) - startM) / 1440)), height: 6)
                            .offset(x: width * CGFloat(startM / 1440))
                    }

                    // 待办提醒标记点
                    ForEach(Array(todayTimedTodos.enumerated()), id: \.offset) { _, entry in
                        Circle()
                            .fill(Color.orange)
                            .frame(width: 6, height: 6)
                            .offset(x: width * CGFloat(entry.minutes / 1440) - 3, y: -9)
                    }

                    // 当前真实时间标记点
                    Circle()
                        .fill(Color.red)
                        .frame(width: 6, height: 6)
                        .offset(x: width * CGFloat(currentFrac) - 3)

                    // 拖动滑块指示器
                    RoundedRectangle(cornerRadius: 3, style: .continuous)
                        .fill(Color.white)
                        .frame(width: 8, height: 18)
                        .shadow(color: .black.opacity(0.35), radius: 3)
                        .offset(x: width * CGFloat(selectedFrac) - 4)
                }
                .frame(maxHeight: .infinity)
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { value in
                            state.stopRoam()
                            let ratio = min(max(Double(value.location.x / width), 0), 1)
                            state.setMinutes(ratio * 1440)
                        }
                )
            }
            .frame(height: 26)

            HStack {
                ForEach(["00:00", "06:00", "12:00", "18:00", "24:00"], id: \.self) { label in
                    Text(label)
                        .font(.system(size: 9.5, weight: .medium))
                        .monospacedDigit()
                        .foregroundStyle(Color.white.opacity(0.75))
                    if label != "24:00" { Spacer() }
                }
            }
        }
    }

    private func isDayAt(_ minutes: Double) -> Bool {
        minutes >= 360 && minutes < 1110
    }

    private static func weatherSymbol(code: Int, isDay: Bool) -> String {
        switch WMO.kind(code, day: isDay) {
        case .sun: return "sun.max.fill"
        case .moon: return "moon.stars.fill"
        case .partly: return "cloud.sun.fill"
        case .partlyNight: return "cloud.moon.fill"
        case .cloud: return "cloud.fill"
        case .fog: return "cloud.fog.fill"
        case .drizzle: return "cloud.drizzle.fill"
        case .rain: return "cloud.rain.fill"
        case .shower: return "cloud.heavyrain.fill"
        case .snow: return "cloud.snow.fill"
        case .thunder: return "cloud.bolt.rain.fill"
        }
    }
}

/// 纯 SwiftUI 昼夜晴雨动态天空画布（依据分钟数平滑插值色板，并按天气代码叠加星点、柔雾、雨丝或飘雪）。
private struct TimelineSkyCanvas: View {
    let minutes: Double
    let weatherCode: Int

    private var isRain: Bool { (51...67).contains(weatherCode) || (80...82).contains(weatherCode) || (95...99).contains(weatherCode) }
    private var isSnow: Bool { (71...77).contains(weatherCode) || (85...86).contains(weatherCode) }
    private var isCloudy: Bool { [2, 3, 45, 48].contains(weatherCode) }

    var body: some View {
        let colors = skyGradient(minutes: minutes)
        let sunRatio = (minutes - 360) / 750 // 06:00 → 18:30
        let showSun = sunRatio >= -0.05 && sunRatio <= 1.05
        let showStars = minutes < 360 || minutes > 1170

        ZStack {
            LinearGradient(colors: colors, startPoint: .top, endPoint: .bottom)
            TimelineView(.animation(minimumInterval: 1.0 / 24, paused: Motion.reduced)) { context in
                let t = context.date.timeIntervalSinceReferenceDate
                Canvas { canvas, size in
                    if showStars {
                        for i in 0..<18 {
                            let sx = Double((i * 73 + 17) % 100) / 100 * size.width
                            let sy = Double((i * 41 + 11) % 52) / 100 * size.height
                            let twinkle = 0.35 + 0.45 * abs(sin(t * 1.4 + Double(i)))
                            canvas.fill(Path(ellipseIn: CGRect(x: sx, y: sy, width: 2, height: 2)), with: .color(Color.white.opacity(twinkle)))
                        }
                    }
                    if showSun {
                        let cx = size.width * (0.12 + 0.76 * min(max(sunRatio, 0), 1))
                        let cy = size.height * (0.68 - 0.50 * sin(min(max(sunRatio, 0), 1) * .pi))
                        let glow = CGRect(x: cx - 32, y: cy - 32, width: 64, height: 64)
                        canvas.fill(Path(ellipseIn: glow), with: .color(Color.yellow.opacity(0.24)))
                        let disk = CGRect(x: cx - 12, y: cy - 12, width: 24, height: 24)
                        canvas.fill(Path(ellipseIn: disk), with: .color(Color(red: 1, green: 0.94, blue: 0.72).opacity(0.95)))
                    }
                    if isCloudy || isRain {
                        for i in 0..<3 {
                            let drift = Motion.reduced ? 0 : (t * Double(6 + i * 2)).truncatingRemainder(dividingBy: size.width + 120)
                            let x = ((Double(i) * size.width * 0.4 + drift).truncatingRemainder(dividingBy: size.width + 120)) - 60
                            let y = size.height * (0.14 + Double(i) * 0.08)
                            canvas.fill(Path(roundedRect: CGRect(x: x, y: y, width: 92, height: 22), cornerRadius: 11), with: .color(Color.white.opacity(0.14)))
                        }
                    }
                    if isRain {
                        for i in 0..<24 {
                            let rx = Double((i * 47 + 9) % 100) / 100 * size.width
                            let speed = Motion.reduced ? 0 : (t * 170 + Double(i * 31)).truncatingRemainder(dividingBy: size.height + 20)
                            let ry = speed - 10
                            var drop = Path()
                            drop.move(to: CGPoint(x: rx, y: ry))
                            drop.addLine(to: CGPoint(x: rx - 4, y: ry + 11))
                            canvas.stroke(drop, with: .color(Color.white.opacity(0.32)), lineWidth: 1)
                        }
                    } else if isSnow {
                        for i in 0..<18 {
                            let rx = Double((i * 59 + 13) % 100) / 100 * size.width
                            let ry = Motion.reduced ? Double((i * 23) % 100) / 100 * size.height : (t * 26 + Double(i * 19)).truncatingRemainder(dividingBy: size.height)
                            canvas.fill(Path(ellipseIn: CGRect(x: rx, y: ry, width: 2.8, height: 2.8)), with: .color(Color.white.opacity(0.65)))
                        }
                    }
                }
            }
        }
    }

    private func skyGradient(minutes: Double) -> [Color] {
        switch minutes {
        case ..<300: return [Color(hex: 0x0B1026), Color(hex: 0x1A2447)]       // 深夜
        case ..<430: return [Color(hex: 0x2F3561), Color(hex: 0xD9825B)]       // 破晓
        case ..<990: return [Color(hex: 0x1E67B8), Color(hex: 0x62A8E5)]       // 晴昼
        case ..<1150: return [Color(hex: 0x4E3E7B), Color(hex: 0xDF7A57)]      // 黄昏
        default: return [Color(hex: 0x121A3A), Color(hex: 0x27345E)]           // 入夜
        }
    }
}
