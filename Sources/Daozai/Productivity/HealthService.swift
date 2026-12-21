import AppKit
import Combine
import CoreGraphics
import Foundation

/// 健康提醒：喝水与久坐（规则移植自岛仔 extras.rs / app.rs）。
/// - 只在提醒时段内、且不在午休时提醒；专注计时进行中不提醒久坐。
/// - 提醒后保持「待处理」，点「喝一口」「起身了」或点提示后才重新计时。
/// - Mac 上多一条：离开电脑超过 5 分钟（键盘鼠标都没动）就算起身过了，久坐重新计时。
@MainActor
final class HealthService: ObservableObject {
    enum Kind { case water, sit }

    // MARK: 设置

    @Published var waterRemind: Bool { didSet { save("waterRemind", waterRemind) } }
    /// 每日目标（毫升）。
    @Published var waterGoal: Int { didSet { save("waterGoal", waterGoal) } }
    /// 每次记录多少毫升。
    @Published var serving: Int { didSet { save("waterServing", serving) } }
    /// 喝水提醒间隔（分钟）。
    @Published var waterInterval: Int { didSet { save("waterInterval", waterInterval) } }
    @Published var sitRemind: Bool { didSet { save("sitRemind", sitRemind) } }
    /// 坐满多久提醒（分钟）。
    @Published var sitMinutes: Int { didSet { save("sitMinutes", sitMinutes) } }
    /// 离开电脑超过 5 分钟算起身。
    @Published var idleCountsAsStand: Bool { didSet { save("idleCountsAsStand", idleCountsAsStand) } }
    /// 提醒时段（整点，起止相同表示全天）。
    @Published var startHour: Int { didSet { save("healthStartHour", startHour) } }
    @Published var endHour: Int { didSet { save("healthEndHour", endHour) } }
    /// 午休免打扰（从零点起的分钟数）。
    @Published var lunchRest: Bool { didSet { save("lunchRest", lunchRest) } }
    @Published var lunchStart: Int { didSet { save("lunchStart", lunchStart) } }
    @Published var lunchEnd: Int { didSet { save("lunchEnd", lunchEnd) } }
    /// 岛上弹出喝水或久坐提醒时是否同时播放轻提示音。
    @Published var playSound: Bool { didSet { save("healthPlaySound", playSound) } }

    // MARK: 状态

    @Published private(set) var drunk = 0
    @Published private(set) var hours = [Int](repeating: 0, count: 24)
    @Published private(set) var waterPending = false
    @Published private(set) var sitPending = false
    @Published private(set) var lastWaterReminder = Date()
    @Published private(set) var sitStart = Date()
    @Published private(set) var lastDrink: (ml: Int, hour: Int)?
    /// 岛上健康页当前看哪一屏（不保存）。
    @Published var showSit = false
    /// 喝水屏右侧显示环形还是分小时柱状图（不保存）。
    @Published var showChart = false

    var focusing: () -> Bool = { false }
    var onReminder: ((Kind) -> Void)?
    var onGoalReached: (() -> Void)?

    private let defaults = UserDefaults.standard
    private var dayKey = ""
    private var timer: Timer?
    private var lastTick = Date()

    init() {
        let d = UserDefaults.standard
        func int(_ key: String, _ fallback: Int) -> Int { d.object(forKey: key) as? Int ?? fallback }
        func bool(_ key: String, _ fallback: Bool) -> Bool { d.object(forKey: key) as? Bool ?? fallback }
        waterRemind = bool("waterRemind", true)
        waterGoal = min(max(int("waterGoal", 2000), 500), 6000)
        serving = min(max(int("waterServing", 250), 50), 1000)
        waterInterval = min(max(int("waterInterval", 45), 5), 180)
        sitRemind = bool("sitRemind", true)
        sitMinutes = min(max(int("sitMinutes", 60), 15), 180)
        idleCountsAsStand = bool("idleCountsAsStand", true)
        startHour = int("healthStartHour", 9)
        endHour = int("healthEndHour", 22)
        lunchRest = bool("lunchRest", true)
        lunchStart = int("lunchStart", 720)
        lunchEnd = int("lunchEnd", 810)
        playSound = bool("healthPlaySound", true)
        loadDay(DayKey.string(Date()))
        waterPending = bool("waterPending", false)
        sitPending = bool("sitPending", false)
    }

    func start() {
        lastWaterReminder = Date()
        sitStart = Date()
        lastTick = Date()
        let timer = Timer(timeInterval: 20, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        timer.tolerance = 5
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    func stop() {
        timer?.invalidate()
        timer = nil
    }

    // MARK: 计算

    var percent: Double { waterGoal > 0 ? min(Double(drunk) / Double(waterGoal) * 100, 100) : 0 }

    var satMinutes: Int { max(0, Int(Date().timeIntervalSince(sitStart) / 60)) }

    var sitDue: Date { sitStart.addingTimeInterval(TimeInterval(sitMinutes * 60)) }

    var nextWater: Date { lastWaterReminder.addingTimeInterval(TimeInterval(waterInterval * 60)) }

    /// 久坐环：从上次起身到下次提醒的进度。
    var sitProgress: Double {
        if sitPending { return 1 }
        return min(max(Date().timeIntervalSince(sitStart) / TimeInterval(sitMinutes * 60), 0), 1)
    }

    static func inHours(_ hour: Int, start: Int, end: Int) -> Bool {
        if start == end { return true }
        return start < end ? (hour >= start && hour < end) : (hour >= start || hour < end)
    }

    static func inLunch(_ minute: Int, enabled: Bool, start: Int, end: Int) -> Bool {
        guard enabled, start != end else { return false }
        return start < end ? (minute >= start && minute < end) : (minute >= start || minute < end)
    }

    func inLunch(_ date: Date = Date()) -> Bool {
        let c = Calendar.current.dateComponents([.hour, .minute], from: date)
        return Self.inLunch((c.hour ?? 0) * 60 + (c.minute ?? 0), enabled: lunchRest, start: lunchStart, end: lunchEnd)
    }

    /// 此刻能不能弹提醒：在提醒时段内，且不在午休。
    func remindWindow(_ date: Date = Date()) -> Bool {
        let hour = Calendar.current.component(.hour, from: date)
        return Self.inHours(hour, start: startHour, end: endHour) && !inLunch(date)
    }

    /// 键盘鼠标多久没动了（秒）。
    static var idleSeconds: TimeInterval {
        CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: CGEventType(rawValue: ~0)!)
    }

    // MARK: 操作

    /// 「喝一口」：记一次，并确认喝水提醒。
    func drink() {
        let hour = Calendar.current.component(.hour, from: Date())
        let before = drunk
        let wasBelow = percent < 100
        // 和岛仔一样：单日最多记到目标的 4 倍，误点也不会无限累加。
        let total = min(drunk + serving, max(waterGoal, serving) * 4)
        let added = total - drunk
        drunk = total
        hours[hour] += added
        lastDrink = added > 0 ? (added, hour) : nil
        confirm(.water)
        saveDay()
        if wasBelow && percent >= 100 && before < drunk { onGoalReached?() }
    }

    func undoDrink() {
        guard let last = lastDrink else { return }
        drunk = max(0, drunk - last.ml)
        hours[last.hour] = max(0, hours[last.hour] - last.ml)
        lastDrink = nil
        saveDay()
    }

    /// 「起身了」：久坐重新计时。
    func stoodUp() { confirm(.sit) }

    func confirm(_ kind: Kind) {
        switch kind {
        case .water:
            waterPending = false
            lastWaterReminder = Date()
            defaults.set(false, forKey: "waterPending")
        case .sit:
            sitPending = false
            sitStart = Date()
            defaults.set(false, forKey: "sitPending")
        }
    }

    // MARK: 定时

    private func tick() {
        let now = Date()
        let today = DayKey.string(now)
        if today != dayKey {
            loadDay(today)
            lastDrink = nil
        }
        // 两次检查之间隔了很久（电脑睡眠过）：人肯定离开过，两个计时都从现在重新算。
        if now.timeIntervalSince(lastTick) > 300 {
            lastWaterReminder = now
            if !sitPending { sitStart = now }
        }
        lastTick = now

        let idle = Self.idleSeconds
        if idleCountsAsStand && idle >= 300 {
            // 离开电脑：久坐计时一直停在「刚起身」，回来后从零开始。
            sitStart = now
            if sitPending { confirm(.sit) }
        }
        // 人不在电脑前时不弹提醒，回来后再说。
        guard idle < 300, remindWindow(now) else { return }

        if waterRemind && !waterPending && percent < 100 && now.timeIntervalSince(lastWaterReminder) >= TimeInterval(waterInterval * 60) {
            waterPending = true
            defaults.set(true, forKey: "waterPending")
            if playSound { NSSound(named: "Tink")?.play() }
            onReminder?(.water)
        }
        // 专注阶段不打断，等专注结束再提醒。
        if sitRemind && !sitPending && !focusing() && now >= sitDue {
            sitPending = true
            defaults.set(true, forKey: "sitPending")
            if playSound { NSSound(named: "Tink")?.play() }
            onReminder?(.sit)
        }
    }

    // MARK: 保存

    private func save(_ key: String, _ value: Any) { defaults.set(value, forKey: key) }

    private func loadDay(_ today: String) {
        dayKey = today
        if defaults.string(forKey: "waterDay") == today {
            drunk = defaults.integer(forKey: "waterDrunk")
            let saved = defaults.array(forKey: "waterHours") as? [Int] ?? []
            hours = saved.count == 24 ? saved : [Int](repeating: 0, count: 24)
        } else {
            drunk = 0
            hours = [Int](repeating: 0, count: 24)
            saveDay()
        }
    }

    private func saveDay() {
        defaults.set(dayKey, forKey: "waterDay")
        defaults.set(drunk, forKey: "waterDrunk")
        defaults.set(hours, forKey: "waterHours")
    }
}
