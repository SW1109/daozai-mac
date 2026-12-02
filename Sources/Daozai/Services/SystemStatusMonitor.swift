import AppKit
import AudioToolbox
import Carbon
import CoreAudio
import Foundation
import Network

/// 系统状态监听中心：汇总音量、输出设备、大写锁定、输入法与网络变化。
/// 全部采用系统原生事件接口，不开启后台轮询，不需要额外隐私权限。
@MainActor
final class SystemStatusMonitor {
    enum Event {
        case volume(level: Int, muted: Bool)
        case audioOutput(name: String, volume: Int?)
        case capsLock(Bool)
        case inputSource(name: String)
        case network(connected: Bool, kindLabel: String)
    }

    var onEvent: ((Event) -> Void)?
    var onConnectivity: ((Bool) -> Void)?

    private let volumeMonitor = VolumeMonitor()
    private let keyboardMonitor = KeyboardInputMonitor()
    private let networkMonitor = NetworkMonitor()

    func start() {
        volumeMonitor.onEvent = { [weak self] event in self?.onEvent?(event) }
        volumeMonitor.start()

        keyboardMonitor.onCapsLock = { [weak self] on in self?.onEvent?(.capsLock(on)) }
        keyboardMonitor.onInputSource = { [weak self] name in self?.onEvent?(.inputSource(name: name)) }
        keyboardMonitor.start()

        networkMonitor.onConnectivity = { [weak self] connected in self?.onConnectivity?(connected) }
        networkMonitor.onChange = { [weak self] connected, label in
            self?.onEvent?(.network(connected: connected, kindLabel: label))
        }
        networkMonitor.start()
    }

    func stop() {
        volumeMonitor.stop()
        keyboardMonitor.stop()
        networkMonitor.stop()
    }
}

// MARK: - 音量与音频输出设备（CoreAudio / AudioToolbox）

@MainActor
private final class VolumeMonitor {
    var onEvent: ((SystemStatusMonitor.Event) -> Void)?

    private let queue = DispatchQueue(label: "daozai.audio", qos: .utility)
    private var defaultDevice: AudioDeviceID = kAudioObjectUnknown
    private var lastVolume: Float32?
    private var lastMuted: Bool?
    private var started = false

    private var defaultDeviceBlock: AudioObjectPropertyListenerBlock?
    private var deviceVolumeBlock: AudioObjectPropertyListenerBlock?
    private var deviceMuteBlock: AudioObjectPropertyListenerBlock?
    private var listenedVolumeChannel: UInt32 = 0

    func start() {
        guard !started else { return }
        started = true
        installDefaultDeviceListener()
        syncDefaultDevice(notify: false)
    }

    func stop() {
        guard started else { return }
        started = false
        removeDeviceListeners()
        if let block = defaultDeviceBlock {
            var address = AudioObjectPropertyAddress(
                mSelector: kAudioHardwarePropertyDefaultOutputDevice,
                mScope: kAudioObjectPropertyScopeGlobal,
                mElement: kAudioObjectPropertyElementMain
            )
            AudioObjectRemovePropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &address, queue, block)
            defaultDeviceBlock = nil
        }
        defaultDevice = kAudioObjectUnknown
        lastVolume = nil
        lastMuted = nil
    }

    private func installDefaultDeviceListener() {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        let block: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
            DispatchQueue.main.async {
                MainActor.assumeIsolated { self?.syncDefaultDevice(notify: true) }
            }
        }
        defaultDeviceBlock = block
        AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &address, queue, block)
    }

    private func syncDefaultDevice(notify: Bool) {
        let next = Self.currentDefaultOutputDevice()
        guard next != kAudioObjectUnknown else { return }
        if next != defaultDevice {
            removeDeviceListeners()
            defaultDevice = next
            installDeviceListeners(for: next)
            let state = Self.readAudioState(device: next)
            lastVolume = state.volume
            lastMuted = state.muted
            if notify {
                let name = Self.deviceName(next) ?? "音频输出"
                let percent = state.volume.map { Int(($0 * 100).rounded()) }
                onEvent?(.audioOutput(name: name, volume: state.muted == true ? 0 : percent))
            }
        }
    }

    private func installDeviceListeners(for device: AudioDeviceID) {
        let channels: [UInt32] = [kAudioObjectPropertyElementMain, 1, 2]
        for ch in channels {
            var addr = AudioObjectPropertyAddress(
                mSelector: kAudioHardwareServiceDeviceProperty_VirtualMainVolume,
                mScope: kAudioDevicePropertyScopeOutput,
                mElement: ch
            )
            if AudioObjectHasProperty(device, &addr) {
                listenedVolumeChannel = ch
                let block: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
                    DispatchQueue.main.async {
                        MainActor.assumeIsolated { self?.volumeOrMuteChanged() }
                    }
                }
                deviceVolumeBlock = block
                AudioObjectAddPropertyListenerBlock(device, &addr, queue, block)
                break
            }
        }

        var muteAddr = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyMute,
            mScope: kAudioDevicePropertyScopeOutput,
            mElement: kAudioObjectPropertyElementMain
        )
        if AudioObjectHasProperty(device, &muteAddr) {
            let block: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
                DispatchQueue.main.async {
                    MainActor.assumeIsolated { self?.volumeOrMuteChanged() }
                }
            }
            deviceMuteBlock = block
            AudioObjectAddPropertyListenerBlock(device, &muteAddr, queue, block)
        }
    }

    private func removeDeviceListeners() {
        guard defaultDevice != kAudioObjectUnknown else { return }
        if let block = deviceVolumeBlock {
            var addr = AudioObjectPropertyAddress(
                mSelector: kAudioHardwareServiceDeviceProperty_VirtualMainVolume,
                mScope: kAudioDevicePropertyScopeOutput,
                mElement: listenedVolumeChannel
            )
            AudioObjectRemovePropertyListenerBlock(defaultDevice, &addr, queue, block)
            deviceVolumeBlock = nil
        }
        if let block = deviceMuteBlock {
            var muteAddr = AudioObjectPropertyAddress(
                mSelector: kAudioDevicePropertyMute,
                mScope: kAudioDevicePropertyScopeOutput,
                mElement: kAudioObjectPropertyElementMain
            )
            AudioObjectRemovePropertyListenerBlock(defaultDevice, &muteAddr, queue, block)
            deviceMuteBlock = nil
        }
    }

    private func volumeOrMuteChanged() {
        guard started, defaultDevice != kAudioObjectUnknown else { return }
        let state = Self.readAudioState(device: defaultDevice)
        let muted = state.muted ?? false
        guard let volume = state.volume else { return }

        let volumeMoved = lastVolume.map { abs($0 - volume) >= 0.005 } ?? false
        let muteMoved = lastMuted.map { $0 != muted } ?? false
        lastVolume = volume
        lastMuted = muted
        guard volumeMoved || muteMoved else { return }

        let level = min(max(Int((volume * 100).rounded()), 0), 100)
        onEvent?(.volume(level: level, muted: muted || level == 0))
    }

    private static func currentDefaultOutputDevice() -> AudioDeviceID {
        var device = AudioDeviceID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        let status = AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &device)
        return status == noErr ? device : AudioDeviceID(kAudioObjectUnknown)
    }

    private static func deviceName(_ device: AudioDeviceID) -> String? {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioObjectPropertyName,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var name: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        let status = AudioObjectGetPropertyData(device, &address, 0, nil, &size, &name)
        guard status == noErr, let cfName = name?.takeRetainedValue() else { return nil }
        let text = (cfName as String).trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty ? nil : text
    }

    private static func readAudioState(device: AudioDeviceID) -> (volume: Float32?, muted: Bool?) {
        var volume: Float32?
        for ch in [UInt32(kAudioObjectPropertyElementMain), 1, 2] {
            var addr = AudioObjectPropertyAddress(
                mSelector: kAudioHardwareServiceDeviceProperty_VirtualMainVolume,
                mScope: kAudioDevicePropertyScopeOutput,
                mElement: ch
            )
            if AudioObjectHasProperty(device, &addr) {
                var val: Float32 = 0
                var size = UInt32(MemoryLayout<Float32>.size)
                if AudioObjectGetPropertyData(device, &addr, 0, nil, &size, &val) == noErr {
                    volume = min(max(val, 0), 1)
                    break
                }
            }
        }

        var muted: Bool?
        var muteAddr = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyMute,
            mScope: kAudioDevicePropertyScopeOutput,
            mElement: kAudioObjectPropertyElementMain
        )
        if AudioObjectHasProperty(device, &muteAddr) {
            var val: UInt32 = 0
            var size = UInt32(MemoryLayout<UInt32>.size)
            if AudioObjectGetPropertyData(device, &muteAddr, 0, nil, &size, &val) == noErr {
                muted = val != 0
            }
        }
        return (volume, muted)
    }
}

// MARK: - 大写锁定与输入法（NSEvent + Carbon HIToolbox）

@MainActor
private final class KeyboardInputMonitor {
    var onCapsLock: ((Bool) -> Void)?
    var onInputSource: ((String) -> Void)?

    private var monitors: [Any] = []
    private var inputObserver: NSObjectProtocol?
    private var lastCapsLock = NSEvent.modifierFlags.contains(.capsLock)
    private var lastSourceID: String?
    private var inputDebounce: DispatchWorkItem?

    func start() {
        lastCapsLock = NSEvent.modifierFlags.contains(.capsLock)
        if let current = currentInputSource() {
            lastSourceID = current.id
        }

        if let global = NSEvent.addGlobalMonitorForEvents(matching: .flagsChanged, handler: { [weak self] event in
            let caps = event.modifierFlags.contains(.capsLock)
            MainActor.assumeIsolated { self?.handleCapsLock(caps) }
        }) {
            monitors.append(global)
        }
        if let local = NSEvent.addLocalMonitorForEvents(matching: .flagsChanged, handler: { [weak self] event in
            let caps = event.modifierFlags.contains(.capsLock)
            MainActor.assumeIsolated { self?.handleCapsLock(caps) }
            return event
        }) {
            monitors.append(local)
        }

        let name = Notification.Name("com.apple.Carbon.TISNotifySelectedKeyboardInputSourceChanged")
        inputObserver = DistributedNotificationCenter.default().addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.scheduleInputSourceCheck() }
        }
    }

    func stop() {
        monitors.forEach { NSEvent.removeMonitor($0) }
        monitors.removeAll()
        if let inputObserver {
            DistributedNotificationCenter.default().removeObserver(inputObserver)
        }
        inputObserver = nil
        inputDebounce?.cancel()
        inputDebounce = nil
    }

    private func handleCapsLock(_ capsLock: Bool) {
        guard capsLock != lastCapsLock else { return }
        lastCapsLock = capsLock
        onCapsLock?(capsLock)
    }

    private func scheduleInputSourceCheck() {
        inputDebounce?.cancel()
        let work = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated {
                guard let self, let source = self.currentInputSource() else { return }
                guard source.id != self.lastSourceID else { return }
                self.lastSourceID = source.id
                self.onInputSource?(source.name)
            }
        }
        inputDebounce = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.04, execute: work)
    }

    private func currentInputSource() -> (id: String, name: String)? {
        guard let unmanaged = TISCopyCurrentKeyboardInputSource() else { return nil }
        let source = unmanaged.takeRetainedValue()
        guard let idPtr = TISGetInputSourceProperty(source, kTISPropertyInputSourceID),
              let namePtr = TISGetInputSourceProperty(source, kTISPropertyLocalizedName) else { return nil }
        let id = Unmanaged<CFString>.fromOpaque(idPtr).takeUnretainedValue() as String
        let name = Unmanaged<CFString>.fromOpaque(namePtr).takeUnretainedValue() as String
        return (id, name)
    }
}

// MARK: - 网络连接变化（NWPathMonitor）

@MainActor
private final class NetworkMonitor {
    struct State: Equatable {
        var connected: Bool
        var kindLabel: String
    }

    var onChange: ((Bool, String) -> Void)?
    var onConnectivity: ((Bool) -> Void)?

    private let queue = DispatchQueue(label: "daozai.network", qos: .utility)
    private var monitor: NWPathMonitor?
    private var baseline: State?
    private var pendingWork: DispatchWorkItem?

    func start() {
        guard monitor == nil else { return }
        let pathMonitor = NWPathMonitor()
        pathMonitor.pathUpdateHandler = { [weak self] path in
            let next = Self.classify(path)
            DispatchQueue.main.async {
                MainActor.assumeIsolated { self?.apply(next) }
            }
        }
        pathMonitor.start(queue: queue)
        monitor = pathMonitor
    }

    func stop() {
        pendingWork?.cancel()
        pendingWork = nil
        monitor?.cancel()
        monitor = nil
        baseline = nil
    }

    private func apply(_ next: State) {
        guard let baseline else {
            self.baseline = next
            onConnectivity?(next.connected)
            return
        }
        pendingWork?.cancel()
        guard next != baseline else {
            pendingWork = nil
            return
        }
        // 1.5 秒防抖：屏蔽网络切换、VPN 握手、睡眠唤醒瞬间的抖动。
        let work = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated {
                guard let self, next != self.baseline else { return }
                self.baseline = next
                self.onConnectivity?(next.connected)
                self.onChange?(next.connected, next.kindLabel)
            }
        }
        pendingWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5, execute: work)
    }

    // 在网络监听的后台队列里调用，不能隔离在主线程上。
    nonisolated private static func classify(_ path: NWPath) -> State {
        let connected = path.status == .satisfied
        guard connected else { return State(connected: false, kindLabel: "网络") }
        if path.usesInterfaceType(.wiredEthernet) {
            return State(connected: true, kindLabel: "有线网络")
        }
        if path.usesInterfaceType(.wifi) {
            return State(connected: true, kindLabel: "Wi-Fi")
        }
        if path.usesInterfaceType(.cellular) {
            return State(connected: true, kindLabel: "移动热点")
        }
        return State(connected: true, kindLabel: "网络")
    }
}
