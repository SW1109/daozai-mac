import Foundation
import Combine

/// 每秒整点刷新的时钟。只有需要显示时间的小视图订阅它，避免整座岛每秒重绘。
@MainActor
final class ClockService: ObservableObject {
    @Published private(set) var now = Date()
    private var timer: Timer?

    func start() {
        now = Date()
        let nextSecond = Date(timeIntervalSinceReferenceDate: ceil(Date().timeIntervalSinceReferenceDate))
        let timer = Timer(fire: nextSecond, interval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.now = Date() }
        }
        timer.tolerance = 0.05
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    func stop() {
        timer?.invalidate()
        timer = nil
    }
}

enum Formatters {
    private static let locale = Locale(identifier: "zh_CN")

    /// 14:05
    static let time = make("HH:mm")
    /// 11月27日 周五
    static let monthDayWeek = make("M月d日 EEE")
    /// 2026年11月27日 星期五
    static let fullDate = make("yyyy年M月d日 EEEE")

    private static func make(_ format: String) -> DateFormatter {
        let formatter = DateFormatter()
        formatter.locale = locale
        formatter.dateFormat = format
        return formatter
    }

    /// 秒数 → 3:07；未知时显示 --:--。
    static func duration(_ seconds: Double?) -> String {
        guard let seconds, seconds.isFinite, seconds >= 0 else { return "--:--" }
        let total = Int(seconds.rounded(.down))
        return String(format: "%d:%02d", total / 60, total % 60)
    }
}
