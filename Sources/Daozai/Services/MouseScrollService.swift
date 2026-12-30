import AppKit
import ApplicationServices
import Combine

/// 在系统滚轮事件进入前做轻量的 iScroll 风格处理。
/// 只在用户主动打开且拥有辅助功能权限时安装事件 tap，失败时保持系统滚动不变。
final class MouseScrollService {
    struct Configuration: Sendable {
        var enabled = false
        var smooth = true
        var duration = 0.39
        var speedGain = 5.0
        var step = 35.0
        var reverse = false
        var disableSmooth: MouseScrollAxis = .never
        var acceleration = false
    }

    private let lock = NSLock()
    private var configuration = Configuration()
    private var eventTap: CFMachPort?
    private var runLoopSource: CFRunLoopSource?
    private var permissionTimer: Timer?
    private var preferencesCancellable: AnyCancellable?

    var hasAccessibilityPermission: Bool {
        AXIsProcessTrusted()
    }

    @MainActor
    func bind(to preferences: Preferences) {
        update(from: preferences)
        preferencesCancellable = preferences.objectWillChange.sink { [weak self, weak preferences] _ in
            DispatchQueue.main.async {
                guard let self, let preferences else { return }
                self.update(from: preferences)
            }
        }
    }

    @MainActor
    func update(from preferences: Preferences) {
        update(Configuration(
            enabled: preferences.mouseScrollEnabled,
            smooth: preferences.mouseScrollSmooth,
            duration: preferences.mouseScrollAnimationDuration,
            speedGain: preferences.mouseScrollSpeedGain,
            step: preferences.mouseScrollStep,
            reverse: preferences.mouseScrollReverse,
            disableSmooth: preferences.mouseScrollDisableSmooth,
            acceleration: preferences.mouseScrollAcceleration
        ))
    }

    func update(_ next: Configuration) {
        lock.lock()
        configuration = next
        lock.unlock()
        DispatchQueue.main.async { [weak self] in self?.refreshTap() }
    }

    func stop() {
        preferencesCancellable?.cancel()
        preferencesCancellable = nil
        DispatchQueue.main.async { [weak self] in self?.removeTap() }
    }

    private func currentConfiguration() -> Configuration {
        lock.lock()
        defer { lock.unlock() }
        return configuration
    }

    private func refreshTap() {
        let config = currentConfiguration()
        guard config.enabled else {
            removeTap()
            return
        }
        if !hasAccessibilityPermission {
            _ = AXIsProcessTrustedWithOptions([
                kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true
            ] as CFDictionary)
            removeTap()
            permissionTimer?.invalidate()
            permissionTimer = Timer(timeInterval: 2, repeats: true) { [weak self] _ in
                guard let self, self.currentConfiguration().enabled, self.hasAccessibilityPermission else { return }
                self.refreshTap()
            }
            if let permissionTimer {
                RunLoop.main.add(permissionTimer, forMode: .common)
            }
            return
        }
        permissionTimer?.invalidate()
        permissionTimer = nil
        guard eventTap == nil else {
            CGEvent.tapEnable(tap: eventTap!, enable: true)
            return
        }
        let mask = CGEventMask(1 << CGEventType.scrollWheel.rawValue)
        let pointer = Unmanaged.passUnretained(self).toOpaque()
        guard let tap = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .headInsertEventTap,
            options: .defaultTap,
            eventsOfInterest: mask,
            callback: Self.eventTapCallback,
            userInfo: pointer
        ) else { return }
        eventTap = tap
        runLoopSource = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
        if let runLoopSource {
            CFRunLoopAddSource(CFRunLoopGetMain(), runLoopSource, .commonModes)
        }
        CGEvent.tapEnable(tap: tap, enable: true)
    }

    private func removeTap() {
        permissionTimer?.invalidate()
        permissionTimer = nil
        if let eventTap {
            CGEvent.tapEnable(tap: eventTap, enable: false)
        }
        if let runLoopSource {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), runLoopSource, .commonModes)
        }
        eventTap = nil
        runLoopSource = nil
    }

    private static let eventTapCallback: CGEventTapCallBack = { proxy, type, event, refcon in
        guard let refcon else { return Unmanaged.passUnretained(event) }
        let service = Unmanaged<MouseScrollService>.fromOpaque(refcon).takeUnretainedValue()
        return service.handle(proxy: proxy, type: type, event: event)
    }

    private func handle(proxy: CGEventTapProxy, type: CGEventType, event: CGEvent) -> Unmanaged<CGEvent>? {
        guard type == .scrollWheel else { return Unmanaged.passUnretained(event) }
        let config = currentConfiguration()
        guard config.enabled else { return Unmanaged.passUnretained(event) }
        // 连续滚动事件主要来自触控板和 Magic Mouse。这个模块只处理离散的普通鼠标滚轮，
        // 避免改变系统已经调好的触控板惯性与指针体验。
        guard event.getIntegerValueField(.scrollWheelEventIsContinuous) == 0 else {
            return Unmanaged.passUnretained(event)
        }
        if event.getIntegerValueField(.scrollWheelEventMomentumPhase) != 0 {
            return Unmanaged.passUnretained(event)
        }

        let vertical = event.getDoubleValueField(.scrollWheelEventDeltaAxis1)
        let horizontal = event.getDoubleValueField(.scrollWheelEventDeltaAxis2)
        guard vertical != 0 || horizontal != 0 else { return Unmanaged.passUnretained(event) }

        // 不重复投递合成滚轮事件。macOS 原生已经负责高精度滚动的惯性与节奏，
        // 这里只修改当前事件的方向和幅度，再立即放行，避免光标频闪、位置跳动和滚动眩晕。
        mutate(event: event, vertical: vertical, horizontal: horizontal, config: config)
        return Unmanaged.passUnretained(event)
    }

    private func scaled(_ value: Double, config: Configuration) -> Double {
        let gain = 0.8 + ((config.speedGain - 2) / 5.0) * 0.4
        let step = 0.8 + ((config.step - 10) / 50.0) * 0.4
        var result = value * gain * step
        if config.reverse { result *= -1 }
        return result
    }

    private func mutate(event: CGEvent, vertical: Double, horizontal: Double, config: Configuration) {
        let nextVertical = scaled(vertical, config: config)
        let nextHorizontal = scaled(horizontal, config: config)
        event.setDoubleValueField(.scrollWheelEventDeltaAxis1, value: nextVertical)
        event.setDoubleValueField(.scrollWheelEventDeltaAxis2, value: nextHorizontal)
        event.setDoubleValueField(.scrollWheelEventPointDeltaAxis1, value: nextVertical)
        event.setDoubleValueField(.scrollWheelEventPointDeltaAxis2, value: nextHorizontal)
    }

}
