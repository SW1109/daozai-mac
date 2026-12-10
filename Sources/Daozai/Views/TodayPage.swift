import SwiftUI

struct TodayPage: View {
    @ObservedObject var clock: ClockService
    @ObservedObject var battery: BatteryService
    @ObservedObject var calendar: CalendarService
    @ObservedObject var weather: WeatherService
    @ObservedObject var bluetooth: BluetoothService
    @ObservedObject var todos: TodoStore
    @ObservedObject var focus: FocusTimer
    var onSelectPage: ((IslandPage) -> Void)?

    var body: some View {
        let lunar = LunarCache.shared.info(for: clock.now)
        let todoProgress = todos.progress(today: DayKey.string(clock.now))
        HStack(alignment: .center, spacing: 18) {
            VStack(alignment: .leading, spacing: 4) {
                Text(ClockOptions.current.text(clock.now))
                    .font(.system(size: ClockOptions.current.seconds || ClockOptions.current.period != 0 ? 30 : 40, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                Text(Formatters.fullDate.string(from: clock.now))
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(Color.ink.opacity(0.6))
                if let next = calendar.events.first(where: { !$0.isAllDay && $0.end > clock.now }) {
                    Button {
                        onSelectPage?(.agenda)
                    } label: {
                        Label {
                            Text(next.isOngoing(at: clock.now) ? "进行中：\(next.title)" : "\(Formatters.time.string(from: next.start)) \(next.title)")
                                .lineLimit(1)
                        } icon: {
                            Circle().fill(next.color).frame(width: 6, height: 6)
                        }
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(Color.ink.opacity(0.75))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .padding(.top, 2)
                    .help("点按查看日程")
                }
                if focus.running || todoProgress.total > 0 {
                    HStack(spacing: 6) {
                        if focus.running {
                            Button {
                                onSelectPage?(.focus)
                            } label: {
                                Label(focus.clockText, systemImage: focus.phase == .focus ? "timer" : "cup.and.saucer.fill")
                                    .font(.system(size: 10.5, weight: .semibold))
                                    .monospacedDigit()
                                    .foregroundStyle(focus.phase == .rest ? FocusPage.rest : FocusPage.focusTop)
                                    .padding(.horizontal, 7)
                                    .frame(height: 20)
                                    .background(Capsule().fill(Color.ink.opacity(0.08)))
                            }
                            .buttonStyle(.plain)
                            .help("正在\(focus.phase.label)，点按进入专注页")
                        }
                        if todoProgress.total > 0 {
                            let allDone = todoProgress.done == todoProgress.total
                            Button {
                                onSelectPage?(.todo)
                            } label: {
                                Label(allDone ? "待办已清" : "待办 \(todoProgress.done)/\(todoProgress.total)", systemImage: "checklist")
                                    .font(.system(size: 10.5, weight: .medium))
                                    .monospacedDigit()
                                    .foregroundStyle(allDone ? Color.green : Color.ink.opacity(0.78))
                                    .padding(.horizontal, 7)
                                    .frame(height: 20)
                                    .background(Capsule().fill(Color.ink.opacity(0.08)))
                            }
                            .buttonStyle(.plain)
                            .help("点按查看今日待办")
                        }
                    }
                    .padding(.top, 2)
                }
            }

            Spacer(minLength: 0)

            VStack(alignment: .trailing, spacing: 8) {
                if let snapshot = weather.snapshot {
                    Button {
                        onSelectPage?(.weather)
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: snapshot.kind.symbol)
                                .symbolRenderingMode(.multicolor)
                            Text("\(WeatherPage.degrees(snapshot.temp)) \(snapshot.description)")
                                .monospacedDigit()
                        }
                        .font(.system(size: 13, weight: .semibold))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help("点按查看天气预报")
                }
                if let lunar {
                    Text("农历\(lunar.label)")
                        .font(.system(size: 14, weight: .semibold))
                    if let term = lunar.solarTerm {
                        Text(term)
                            .font(.system(size: 11, weight: .semibold))
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(Capsule().fill(Color.green.opacity(0.28)))
                    }
                }
                if battery.hasBattery, let level = battery.level {
                    HStack(spacing: 6) {
                        BatteryGlyph(level: level, charging: battery.isCharging || battery.isPluggedIn)
                        Text(battery.isCharging ? "\(level)% · 充电中" : "\(level)%")
                            .font(.system(size: 12, weight: .medium))
                            .monospacedDigit()
                    }
                    .foregroundStyle(Color.ink.opacity(0.75))
                }
                // 已连接的耳机电量（只显示第一个有电量的设备）。
                if let device = bluetooth.connected.first(where: { $0.hasBattery }), let summary = device.batterySummary {
                    Button {
                        onSelectPage?(.devices)
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: device.kind.symbol)
                            Text(summary).monospacedDigit()
                        }
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(Color.ink.opacity(0.7))
                        .lineLimit(1)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help("点按查看设备电量")
                }
            }
        }
    }
}
