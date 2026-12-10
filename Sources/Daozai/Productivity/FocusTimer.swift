import AppKit
import Combine
import Foundation

/// 番茄专注：专注 / 休息两个阶段，到点自动切到下一阶段并暂停，等用户开始（与岛仔 `Pomo` 一致）。
/// 剩余时间按结束时刻计算，电脑睡眠或界面卡顿也不会走慢。
@MainActor
final class FocusTimer: ObservableObject {
    enum Phase: String {
        case focus, rest

        var label: String { self == .focus ? "专注" : "休息" }
        var next: Phase { self == .focus ? .rest : .focus }
    }

    @Published private(set) var phase: Phase = .focus
    @Published private(set) var remaining: TimeInterval = 25 * 60
    @Published private(set) var running = false
    /// 今天完成了几次专注。
    @Published private(set) var completedToday = 0
    /// 每点一次「重置」转一圈。
    @Published private(set) var resetSpins = 0

    static let focusPresets = [15, 25, 45, 60]

    @Published var focusMinutes: Int {
        didSet {
            defaults.set(focusMinutes, forKey: "focusMinutes")
            if !running && phase == .focus { remaining = duration(.focus) }
        }
    }
    @Published var restMinutes: Int {
        didSet {
            defaults.set(restMinutes, forKey: "restMinutes")
            if !running && phase == .rest { remaining = duration(.rest) }
        }
    }
    /// 阶段结束时播放提示音。
    @Published var playSound: Bool {
        didSet { defaults.set(playSound, forKey: "focusSound") }
    }

    /// 一个阶段结束：（结束的阶段，下一个阶段）。
    var onFinished: ((Phase, Phase) -> Void)?

    private let defaults = UserDefaults.standard
    private var endsAt: Date?
    private var timer: Timer?

    init() {
        focusMinutes = min(max(UserDefaults.standard.object(forKey: "focusMinutes") as? Int ?? 25, 1), 180)
        restMinutes = min(max(UserDefaults.standard.object(forKey: "restMinutes") as? Int ?? 5, 1), 60)
        playSound = UserDefaults.standard.object(forKey: "focusSound") as? Bool ?? true
        remaining = TimeInterval(focusMinutes * 60)
        let today = DayKey.string(Date())
        completedToday = defaults.string(forKey: "focusDay") == today ? defaults.integer(forKey: "focusCount") : 0
    }

    func duration(_ phase: Phase) -> TimeInterval {
        TimeInterval((phase == .focus ? focusMinutes : restMinutes) * 60)
    }

    /// 环形进度：剩余比例 1 → 0（续钟超出预设时长时以当前剩余为基准，避免圆环溢出）。
    var progress: Double {
        let total = max(duration(phase), remaining)
        return total > 0 ? min(max(remaining / total, 0), 1) : 0
    }

    var isFocusing: Bool { running && phase == .focus }

    var clockText: String {
        let secs = Int(max(remaining, 0).rounded(.up))
        return String(format: "%02d:%02d", secs / 60, secs % 60)
    }

    var endsAtText: String? {
        guard running, let endsAt else { return nil }
        return Formatters.time.string(from: endsAt)
    }

    func toggle() { running ? pause() : start() }

    func start() {
        guard !running else { return }
        if remaining <= 0 { remaining = duration(phase) }
        endsAt = Date().addingTimeInterval(remaining)
        running = true
        let timer = Timer(timeInterval: 0.5, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        timer.tolerance = 0.1
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    func pause() {
        guard running else { return }
        tick()
        running = false
        endsAt = nil
        timer?.invalidate()
        timer = nil
    }

    func reset() {
        pause()
        remaining = duration(phase)
        resetSpins += 1
    }

    func select(_ next: Phase) {
        guard next != phase else { return }
        pause()
        phase = next
        remaining = duration(next)
    }

    /// 应用快捷专注时长预设（同步保存到用户设置并在未计时时立即刷新倒计时）。
    func applyFocusPreset(_ minutes: Int) {
        let clamped = min(max(minutes, 1), 180)
        focusMinutes = clamped
        if !running && phase == .focus {
            remaining = TimeInterval(clamped * 60)
        }
    }

    /// 为当前阶段加时（正在运行则顺延结束时刻，暂停/准备态则直接延长剩余时间）。
    func extend(minutes: Int) {
        guard minutes > 0 else { return }
        let delta = TimeInterval(minutes * 60)
        remaining += delta
        if running, let endsAt {
            self.endsAt = endsAt.addingTimeInterval(delta)
        }
    }

    func stop() {
        timer?.invalidate()
        timer = nil
    }

    private func tick() {
        guard running, let endsAt else { return }
        let left = endsAt.timeIntervalSinceNow
        // 每秒更新一次显示，避免半秒刷新带来多余的重绘。
        let shown = max(left, 0).rounded(.up)
        if shown != remaining.rounded(.up) { remaining = max(left, 0) }
        guard left <= 0 else { return }
        finish()
    }

    private func finish() {
        let finished = phase
        timer?.invalidate()
        timer = nil
        running = false
        endsAt = nil
        if finished == .focus {
            let today = DayKey.string(Date())
            completedToday = defaults.string(forKey: "focusDay") == today ? completedToday + 1 : 1
            defaults.set(today, forKey: "focusDay")
            defaults.set(completedToday, forKey: "focusCount")
        }
        phase = finished.next
        remaining = duration(phase)
        if playSound { NSSound(named: finished == .focus ? "Glass" : "Hero")?.play() }
        onFinished?(finished, phase)
    }
}
