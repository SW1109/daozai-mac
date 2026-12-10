import SwiftUI

/// 展开后的「天气」页：实况 + 七日预报。
struct WeatherPage: View {
    @ObservedObject var weather: WeatherService
    /// 不订阅每秒时钟，改用 60 秒周期更新日照进度与更新时间。
    let clock: ClockService

    var body: some View {
        if let snapshot = weather.snapshot {
            VStack(spacing: 8) {
                TimelineView(.periodic(from: .now, by: 60)) { context in
                    current(snapshot, now: context.date)
                }
                forecast(snapshot)
            }
            .padding(.vertical, 2)
        } else if weather.loading {
            VStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text(weather.automatic ? "正在定位并获取天气…" : "正在获取天气…")
                    .font(.system(size: 12))
                    .foregroundStyle(Color.ink.opacity(0.6))
            }
        } else {
            VStack(spacing: 6) {
                Image(systemName: "cloud.sun")
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(Color.ink.opacity(0.5))
                Text(weather.error ?? "暂无天气数据")
                    .font(.system(size: 12, weight: .semibold))
                    .multilineTextAlignment(.center)
                    .lineLimit(2)
                HStack(spacing: 8) {
                    pill("重试") { weather.refreshManually() }
                    pill("选择城市") { NotificationCenter.default.post(name: .daozaiOpenSettings, object: "weather") }
                }
            }
        }
    }

    private func current(_ snapshot: WeatherSnapshot, now: Date) -> some View {
        HStack(alignment: .center, spacing: 12) {
            Image(systemName: snapshot.kind.symbol)
                .symbolRenderingMode(.multicolor)
                .font(.system(size: 34))
                .frame(width: 44)

            VStack(alignment: .leading, spacing: 2) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(Self.degrees(snapshot.temp))
                        .font(.system(size: 30, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                    Text(snapshot.description)
                        .font(.system(size: 13, weight: .semibold))
                }
                HStack(spacing: 5) {
                    Text(placeLine(snapshot, now: now))
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(Color.ink.opacity(0.5))
                        .lineLimit(1)
                    if weather.loading {
                        ProgressView().controlSize(.mini)
                    } else if weather.canRefreshManually {
                        Button {
                            weather.refreshManually()
                        } label: {
                            Image(systemName: "arrow.clockwise")
                                .font(.system(size: 9, weight: .bold))
                                .foregroundStyle(Color.ink.opacity(0.55))
                        }
                        .buttonStyle(.plain)
                        .help("立即刷新天气")
                    }
                }
            }

            Spacer(minLength: 0)

            VStack(alignment: .trailing, spacing: 3) {
                if let high = snapshot.high, let low = snapshot.low {
                    detail("thermometer.medium", "\(Self.degrees(low)) / \(Self.degrees(high))")
                }
                HStack(spacing: 8) {
                    if let feels = snapshot.feels { detail("figure.walk", "体感 \(Self.degrees(feels))") }
                    if let humidity = snapshot.humidity { detail("humidity.fill", "\(humidity)%") }
                }
                HStack(spacing: 8) {
                    if let wind = snapshot.wind { detail("wind", String(format: "%.0f km/h", wind)) }
                    if let times = snapshot.sunTimes {
                        SunProgressView(times: times, now: now)
                    } else if let sunrise = snapshot.sunrise, let sunset = snapshot.sunset {
                        detail("sunrise.fill", "\(sunrise)–\(sunset)")
                    }
                }
            }
        }
    }

    private func forecast(_ snapshot: WeatherSnapshot) -> some View {
        HStack(spacing: 0) {
            ForEach(snapshot.days) { day in
                VStack(spacing: 2) {
                    Text(day.label)
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(Color.ink.opacity(day.label == "今天" ? 0.95 : 0.6))
                    Image(systemName: WMO.kind(day.code, day: true).symbol)
                        .symbolRenderingMode(.multicolor)
                        .font(.system(size: 13))
                        .frame(height: 16)
                    Text("\(Int(day.high.rounded()))°")
                        .font(.system(size: 10, weight: .semibold))
                        .monospacedDigit()
                    Text("\(Int(day.low.rounded()))°")
                        .font(.system(size: 10))
                        .monospacedDigit()
                        .foregroundStyle(Color.ink.opacity(0.5))
                    Text(day.rain >= 10 ? "\(day.rain)%" : " ")
                        .font(.system(size: 8, weight: .semibold))
                        .monospacedDigit()
                        .foregroundStyle(Color.cyan.opacity(0.85))
                }
                .frame(maxWidth: .infinity)
                .help(day.rain > 0 ? "\(WMO.describe(day.code)) · 降水概率 \(day.rain)%" : WMO.describe(day.code))
            }
        }
        .padding(.vertical, 4)
        .background(RoundedRectangle(cornerRadius: 10).fill(Color.ink.opacity(0.06)))
    }

    private func placeLine(_ snapshot: WeatherSnapshot, now: Date) -> String {
        var parts = [snapshot.auto ? "\(snapshot.place)（自动定位）" : snapshot.place]
        let minutes = Int(now.timeIntervalSince(snapshot.at) / 60)
        parts.append(minutes < 1 ? "刚刚更新" : "\(minutes) 分钟前更新")
        if weather.error != nil { parts.append("刷新失败") }
        return parts.joined(separator: " · ")
    }

    private func detail(_ symbol: String, _ text: String) -> some View {
        Label {
            Text(text).monospacedDigit()
        } icon: {
            Image(systemName: symbol)
        }
        .font(.system(size: 10, weight: .medium))
        .foregroundStyle(Color.ink.opacity(0.7))
        .labelStyle(.titleAndIcon)
    }

    private func pill(_ title: String, action: @escaping () -> Void) -> some View {
        Button(title, action: action)
            .buttonStyle(.plain)
            .font(.system(size: 11, weight: .semibold))
            .padding(.horizontal, 10)
            .padding(.vertical, 4)
            .background(Capsule().fill(Color.ink.opacity(0.14)))
    }

    static func degrees(_ value: Double) -> String {
        "\(Int(value.rounded()))°"
    }
}

/// 日出到日落的紧凑进度条。
struct SunProgressView: View {
    let times: SunTimes
    let now: Date

    var body: some View {
        let progress = times.progress(now.timeIntervalSince1970)
        HStack(spacing: 4) {
            Text(times.clock(times.sunrise))
                .monospacedDigit()
            ZStack(alignment: .leading) {
                Capsule()
                    .fill(Color.ink.opacity(0.18))
                    .frame(width: 34, height: 3)
                if let progress {
                    Capsule()
                        .fill(Color.yellow.opacity(0.85))
                        .frame(width: max(3, 34 * CGFloat(progress)), height: 3)
                    Circle()
                        .fill(Color.yellow)
                        .frame(width: 5, height: 5)
                        .offset(x: max(0, min(29, 34 * CGFloat(progress) - 2.5)))
                }
            }
            .frame(width: 34, height: 6)
            Text(times.clock(times.sunset))
                .monospacedDigit()
        }
        .font(.system(size: 10, weight: .medium))
        .foregroundStyle(Color.ink.opacity(0.7))
        .help("日出 \(times.clock(times.sunrise)) · 日中 \(times.clock(times.midpoint)) · 日落 \(times.clock(times.sunset))")
    }
}
