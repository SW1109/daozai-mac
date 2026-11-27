import Foundation
import IOKit.ps
import Combine

extension Notification.Name {
    static let daozaiPowerSourceChanged = Notification.Name("daozai.powerSourceChanged")
}

/// 电量与电源状态（IOKit 电源接口，无需任何权限）。
@MainActor
final class BatteryService: ObservableObject {
    @Published private(set) var hasBattery = false
    @Published private(set) var level: Int?
    @Published private(set) var isCharging = false
    @Published private(set) var isPluggedIn = true

    /// 接通 / 断开电源时回调：(是否接通, 电量)。
    var onPowerSourceChange: (@MainActor (Bool, Int?) -> Void)?
    /// 笔记本未接通电源时电量跨过阈值回调：电量百分比。
    var onLowBattery: (@MainActor (Int) -> Void)?
    var lowBatteryThreshold: () -> Int = { 20 }

    private var runLoopSource: CFRunLoopSource?
    private var observer: NSObjectProtocol?
    private var timer: Timer?

    func start() {
        refresh(notify: false)

        observer = NotificationCenter.default.addObserver(
            forName: .daozaiPowerSourceChanged, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh(notify: true) }
        }

        // 电源变化时系统立即回调（C 函数指针，不能捕获上下文，所以转发成通知）。
        if let source = IOPSNotificationCreateRunLoopSource({ _ in
            NotificationCenter.default.post(name: .daozaiPowerSourceChanged, object: nil)
        }, nil)?.takeRetainedValue() {
            CFRunLoopAddSource(CFRunLoopGetMain(), source, .defaultMode)
            runLoopSource = source
        }

        // 电量百分比变化不一定触发回调，低频轮询兜底。
        let timer = Timer(timeInterval: 60, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh(notify: true) }
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    func stop() {
        if let runLoopSource {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), runLoopSource, .defaultMode)
        }
        runLoopSource = nil
        if let observer {
            NotificationCenter.default.removeObserver(observer)
        }
        observer = nil
        timer?.invalidate()
        timer = nil
    }

    func refresh(notify: Bool) {
        let snapshot = Self.read()
        let previousLevel = level
        let wasPluggedIn = isPluggedIn
        hasBattery = snapshot.hasBattery
        level = snapshot.level
        isCharging = snapshot.charging
        isPluggedIn = snapshot.pluggedIn
        guard notify, snapshot.hasBattery else { return }
        if wasPluggedIn != snapshot.pluggedIn {
            onPowerSourceChange?(snapshot.pluggedIn, snapshot.level)
        }
        if Self.shouldWarnLowBattery(
            previous: previousLevel,
            current: snapshot.level,
            pluggedIn: snapshot.pluggedIn,
            threshold: lowBatteryThreshold()
        ), let current = snapshot.level {
            onLowBattery?(current)
        }
    }

    /// 拔掉电源使用电池时，电量跨过设定阈值提醒一次；降到 10% 及以下再紧急提醒一次。
    nonisolated static func shouldWarnLowBattery(previous: Int?, current: Int?, pluggedIn: Bool, threshold: Int) -> Bool {
        guard !pluggedIn, threshold > 0, let current, current <= threshold else { return false }
        guard let previous else { return false }
        if previous > threshold { return true }
        return previous > 10 && current <= 10
    }

    private struct Snapshot {
        var hasBattery = false
        var level: Int?
        var charging = false
        var pluggedIn = true
    }

    nonisolated private static func read() -> Snapshot {
        var snapshot = Snapshot()
        guard let blob = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let list = IOPSCopyPowerSourcesList(blob)?.takeRetainedValue() else {
            return snapshot
        }
        for source in (list as NSArray) as [AnyObject] {
            guard let descriptionRef = IOPSGetPowerSourceDescription(blob, source)?.takeUnretainedValue(),
                  let description = (descriptionRef as NSDictionary) as? [String: Any],
                  (description["Type"] as? String) == "InternalBattery" else { continue }
            snapshot.hasBattery = true
            let current = description["Current Capacity"] as? Int ?? 0
            let capacity = description["Max Capacity"] as? Int ?? 100
            snapshot.level = capacity > 0 ? Int((Double(current) / Double(capacity) * 100).rounded()) : nil
            snapshot.charging = description["Is Charging"] as? Bool ?? false
            snapshot.pluggedIn = (description["Power Source State"] as? String) == "AC Power"
        }
        return snapshot
    }
}
