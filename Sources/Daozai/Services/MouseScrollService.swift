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
    private let marker: Int64 = 0x44415A4F49534352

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
        if event.getIntegerValueField(.eventSourceUserData) == marker {
            return Unmanaged.passUnretained(event)
        }
        let config = currentConfiguration()
        guard config.enabled else { return Unmanaged.passUnretained(event) }
        if event.getIntegerValueField(.scrollWheelEventMomentumPhase) != 0 {
            return Unmanaged.passUnretained(event)
        }

        let vertical = event.getDoubleValueField(.scrollWheelEventDeltaAxis1)
        let horizontal = event.getDoubleValueField(.scrollWheelEventDeltaAxis2)
        guard vertical != 0 || horizontal != 0 else { return Unmanaged.passUnretained(event) }

        let shouldSmoothVertical = config.smooth && config.disableSmooth != .vertical && config.disableSmooth != .always
        let shouldSmoothHorizontal = config.smooth && config.disableSmooth != .horizontal && config.disableSmooth != .always
        // 普通机械鼠标上报的是离散的 line delta。拆成多个合成事件会被部分应用丢弃，
        // 这类事件直接修改后放行，确保滚轮始终有响应。
        guard event.getIntegerValueField(.scrollWheelEventIsContinuous) != 0 || event.getIntegerValueField(.scrollWheelEventPointDeltaAxis1) != 0 || event.getIntegerValueField(.scrollWheelEventPointDeltaAxis2) != 0 else {
            mutate(event: event, vertical: vertical, horizontal: horizontal, config: config)
            return Unmanaged.passUnretained(event)
        }
        guard shouldSmoothVertical || shouldSmoothHorizontal else {
            mutate(event: event, vertical: vertical, horizontal: horizontal, config: config)
            return Unmanaged.passUnretained(event)
        }

        let frames = max(2, min(14, Int((config.duration * 30).rounded())))
        let verticalTarget = shouldSmoothVertical ? scaled(vertical, config: config) : vertical
        let horizontalTarget = shouldSmoothHorizontal ? scaled(horizontal, config: config) : horizontal
        postInterpolatedCopies(of: event, vertical: verticalTarget, horizontal: horizontalTarget, frames: frames, config: config)
        return nil
    }

    private func scaled(_ value: Double, config: Configuration) -> Double {
        let gain = max(0.2, config.speedGain / 5.0)
        let step = max(1, config.step / 35.0)
        var result = value * gain * step
        if config.reverse { result *= -1 }
        return result
    }

    private func mutate(event: CGEvent, vertical: Double, horizontal: Double, config: Configuration) {
        let nextVertical = config.reverse ? -vertical : vertical
        let nextHorizontal = config.reverse ? -horizontal : horizontal
        event.setIntegerValueField(.scrollWheelEventDeltaAxis1, value: Int64(nextVertical.rounded()))
        event.setIntegerValueField(.scrollWheelEventDeltaAxis2, value: Int64(nextHorizontal.rounded()))
        event.setIntegerValueField(.scrollWheelEventPointDeltaAxis1, value: Int64(nextVertical.rounded()))
        event.setIntegerValueField(.scrollWheelEventPointDeltaAxis2, value: Int64(nextHorizontal.rounded()))
        event.setIntegerValueField(.eventSourceUserData, value: marker)
    }

    private func postInterpolatedCopies(of event: CGEvent, vertical: Double, horizontal: Double, frames: Int, config: Configuration) {
        let interval = max(0.004, config.duration / Double(frames))
        let sourceVertical = event.getDoubleValueField(.scrollWheelEventDeltaAxis1)
        let sourceHorizontal = event.getDoubleValueField(.scrollWheelEventDeltaAxis2)
        let needsAcceleration = config.acceleration
        for index in 1...frames {
            let progress = Double(index) / Double(frames)
            let eased = needsAcceleration ? progress * progress * (3 - 2 * progress) : progress
            let previous = Double(index - 1) / Double(frames)
            let previousEased = needsAcceleration ? previous * previous * (3 - 2 * previous) : previous
            let nextVertical = (vertical * eased).rounded() - (vertical * previousEased).rounded()
            let nextHorizontal = (horizontal * eased).rounded() - (horizontal * previousEased).rounded()
            guard let copy = event.copy() else { continue }
            copy.setIntegerValueField(.scrollWheelEventDeltaAxis1, value: Int64(nextVertical))
            copy.setIntegerValueField(.scrollWheelEventDeltaAxis2, value: Int64(nextHorizontal))
            copy.setIntegerValueField(.scrollWheelEventPointDeltaAxis1, value: Int64(nextVertical))
            copy.setIntegerValueField(.scrollWheelEventPointDeltaAxis2, value: Int64(nextHorizontal))
            copy.setIntegerValueField(.eventSourceUserData, value: marker)
            let delay = interval * Double(index - 1)
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
                copy.post(tap: .cgSessionEventTap)
            }
        }
        _ = sourceVertical
        _ = sourceHorizontal
    }
}
