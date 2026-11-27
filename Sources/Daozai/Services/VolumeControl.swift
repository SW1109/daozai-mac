import AudioToolbox
import CoreAudio
import Foundation

/// 音乐页的音量调节。
///
/// 岛仔 Windows 版调的是音量混合器里播放器自己的音量。macOS 没有按应用调音量的系统接口，所以：
/// - 「音乐」和 Spotify 用它们自己的音量（AppleScript `sound volume`，和播放器里的音量滑块是同一个）；
/// - 其他播放器（网易云、QQ 音乐、浏览器……）调系统输出音量。
/// 只在音乐页显示时读取；拖动时节流发送，松手时再发一次最终值。
@MainActor
final class VolumeControl: ObservableObject {
    enum Target: Equatable {
        case system
        case app(MediaSource)

        var label: String {
            switch self {
            case .system: return "系统音量"
            case .app(let source): return source == .appleMusic ? "「音乐」音量" : "Spotify 音量"
            }
        }
    }

    @Published private(set) var target: Target = .system
    /// 0–1
    @Published private(set) var level: Double = 0.5
    @Published private(set) var muted = false
    @Published private(set) var available = true

    private var timer: Timer?
    private var visible = 0
    private var dragging = false
    private var sending = false
    private var pending: Double?
    private var lastSent = Date.distantPast
    /// 静音前的音量（播放器音量没有静音开关，用 0 代替）。
    private var beforeMute: Double?
    /// AppleScript 不可用（没给「自动化」权限）的播放器：改调系统音量。
    private var scriptDenied: Set<MediaSource> = []

    /// 当前播放器变了。
    func attach(bundleID: String?) {
        let source = MediaSource.allCases.first { $0.bundleID == bundleID }
        let next: Target = source.flatMap { scriptDenied.contains($0) ? nil : Target.app($0) } ?? .system
        guard next != target else { return }
        target = next
        beforeMute = nil
        if visible > 0 { read() }
    }

    func appear() {
        visible += 1
        guard visible == 1 else { return }
        read()
        let timer = Timer(timeInterval: 1.5, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.read() }
        }
        timer.tolerance = 0.3
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    func disappear() {
        visible = max(visible - 1, 0)
        guard visible == 0 else { return }
        timer?.invalidate()
        timer = nil
    }

    // MARK: - 读取

    private func read() {
        guard !dragging, !sending else { return }
        switch target {
        case .system:
            let state = SystemVolume.read()
            available = state.volume != nil
            if let volume = state.volume { level = volume }
            muted = state.muted
        case .app(let source):
            let target = self.target
            Task { [weak self] in
                let result = await AppleScriptRunner.run("tell application \"\(source.scriptName)\" to get sound volume", timeout: 2)
                guard let self, self.target == target, !self.dragging, !self.sending else { return }
                switch result {
                case .success(let text):
                    if let value = Double(text.trimmingCharacters(in: .whitespaces)) {
                        self.level = min(max(value / 100, 0), 1)
                        self.muted = value <= 0
                        self.available = true
                    }
                case .failure(let failure):
                    self.scriptFailed(source, failure)
                }
            }
        }
    }

    private func scriptFailed(_ source: MediaSource, _ failure: AppleScriptRunner.Failure) {
        // -1743：没有「自动化」权限；-600：播放器没在运行。都改调系统音量。
        if failure.message.contains("-1743") || failure.message.contains("-600") || failure.message.contains("-1728") {
            scriptDenied.insert(source)
            target = .system
            read()
        }
    }

    // MARK: - 调整

    /// 拖动滑块。`final` 为 true 表示松手。
    func set(_ value: Double, final: Bool) {
        let value = min(max(value, 0), 1)
        level = value
        muted = value <= 0.001
        dragging = !final
        if !muted { beforeMute = nil }
        // 拖动中最多每 0.12 秒发一次；松手时一定发最终值。
        if final || Date().timeIntervalSince(lastSent) >= 0.12 {
            send(value)
        }
    }

    func toggleMute() {
        switch target {
        case .system:
            let next = !muted
            if SystemVolume.setMuted(next) { muted = next }
        case .app:
            if muted || level <= 0.001 {
                set(beforeMute ?? 0.5, final: true)
                beforeMute = nil
            } else {
                beforeMute = level
                set(0, final: true)
            }
        }
    }

    /// 键盘上下键、滚轮：每次 ±6%。
    func step(_ delta: Double) {
        set(level + delta, final: true)
    }

    private func send(_ value: Double) {
        lastSent = Date()
        switch target {
        case .system:
            _ = SystemVolume.set(Float(value))
            if value > 0.001 && muted == false { _ = SystemVolume.setMuted(false) }
        case .app(let source):
            if sending {
                pending = value
                return
            }
            sending = true
            let percent = Int((value * 100).rounded())
            Task { [weak self] in
                let result = await AppleScriptRunner.run("tell application \"\(source.scriptName)\" to set sound volume to \(percent)", timeout: 2)
                guard let self else { return }
                self.sending = false
                if case .failure(let failure) = result { self.scriptFailed(source, failure) }
                if let next = self.pending {
                    self.pending = nil
                    self.send(next)
                }
            }
        }
    }
}

/// 系统默认输出设备的音量（CoreAudio）。
enum SystemVolume {
    static func defaultDevice() -> AudioDeviceID? {
        var device = AudioDeviceID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        let status = AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &device)
        return status == noErr && device != kAudioObjectUnknown ? device : nil
    }

    private static func volumeAddress() -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(
            mSelector: kAudioHardwareServiceDeviceProperty_VirtualMainVolume,
            mScope: kAudioDevicePropertyScopeOutput,
            mElement: kAudioObjectPropertyElementMain
        )
    }

    private static func muteAddress() -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyMute,
            mScope: kAudioDevicePropertyScopeOutput,
            mElement: kAudioObjectPropertyElementMain
        )
    }

    static func read() -> (volume: Double?, muted: Bool) {
        guard let device = defaultDevice() else { return (nil, false) }
        var volume = Float32(0)
        var size = UInt32(MemoryLayout<Float32>.size)
        var address = volumeAddress()
        var level: Double?
        if AudioObjectHasProperty(device, &address),
           AudioObjectGetPropertyData(device, &address, 0, nil, &size, &volume) == noErr {
            level = Double(volume)
        }
        var mute = UInt32(0)
        size = UInt32(MemoryLayout<UInt32>.size)
        var muteAddr = muteAddress()
        let muted = AudioObjectHasProperty(device, &muteAddr)
            && AudioObjectGetPropertyData(device, &muteAddr, 0, nil, &size, &mute) == noErr && mute != 0
        return (level, muted)
    }

    @discardableResult
    static func set(_ value: Float) -> Bool {
        guard let device = defaultDevice() else { return false }
        var volume = Float32(min(max(value, 0), 1))
        var address = volumeAddress()
        var settable: DarwinBoolean = false
        guard AudioObjectHasProperty(device, &address),
              AudioObjectIsPropertySettable(device, &address, &settable) == noErr, settable.boolValue else { return false }
        return AudioObjectSetPropertyData(device, &address, 0, nil, UInt32(MemoryLayout<Float32>.size), &volume) == noErr
    }

    @discardableResult
    static func setMuted(_ muted: Bool) -> Bool {
        guard let device = defaultDevice() else { return false }
        var value = UInt32(muted ? 1 : 0)
        var address = muteAddress()
        var settable: DarwinBoolean = false
        guard AudioObjectHasProperty(device, &address),
              AudioObjectIsPropertySettable(device, &address, &settable) == noErr, settable.boolValue else { return false }
        return AudioObjectSetPropertyData(device, &address, 0, nil, UInt32(MemoryLayout<UInt32>.size), &value) == noErr
    }
}
