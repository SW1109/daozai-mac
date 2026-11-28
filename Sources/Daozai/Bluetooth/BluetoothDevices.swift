import Foundation
import IOBluetooth

/// 一个已配对的蓝牙设备及其电量。电量为 nil 表示设备没有报告（或者报告的是 0，即未知）。
struct BluetoothDevice: Identifiable, Equatable, Sendable {
    enum Kind: Equatable, Sendable {
        case airpods, airpodsPro, airpodsMax, headphones, speaker, keyboard, mouse, gamepad, phone, computer, watch, receiver, other

        var symbol: String {
            switch self {
            case .airpods: return "airpods"
            case .airpodsPro: return "airpodspro"
            case .airpodsMax: return "airpodsmax"
            case .headphones: return "headphones"
            case .speaker: return "hifispeaker.fill"
            case .keyboard: return "keyboard"
            case .mouse: return "computermouse.fill"
            case .gamepad: return "gamecontroller.fill"
            case .phone: return "iphone"
            case .computer: return "laptopcomputer"
            case .watch: return "applewatch"
            case .receiver: return "antenna.radiowaves.left.and.right"
            case .other: return "dot.radiowaves.left.and.right"
            }
        }

        var isAudio: Bool {
            switch self {
            case .airpods, .airpodsPro, .airpodsMax, .headphones, .speaker: return true
            default: return false
            }
        }
    }

    var id: String
    var name: String
    var kind: Kind
    var connected: Bool
    /// 单个电池（大多数耳机、键盘鼠标）。
    var single: Int?
    /// AirPods 这类左右分开报告的。
    var left: Int?
    var right: Int?
    var caseLevel: Int?
    var receiver: String? = nil

    var hasBattery: Bool { single != nil || left != nil || right != nil || caseLevel != nil }

    /// 判断「电量低」用的数值：耳机取左右里低的那个，不看充电盒。
    var lowest: Int? {
        let values = [single, left, right].compactMap { $0 }
        return values.min()
    }

    /// 「L 80% · R 75% · 盒 50%」「60%」。
    var batterySummary: String? {
        var parts: [String] = []
        if let single { parts.append("\(single)%") }
        if let left { parts.append("左 \(left)%") }
        if let right { parts.append("右 \(right)%") }
        if let caseLevel { parts.append("盒 \(caseLevel)%") }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    /// 按名字和蓝牙设备类别判断图标。类别见蓝牙规范的 Class of Device。
    static func kind(name: String, major: UInt32, minor: UInt32) -> Kind {
        let lower = name.lowercased()
        if lower.contains("airpods max") { return .airpodsMax }
        if lower.contains("airpods pro") { return .airpodsPro }
        if lower.contains("airpods") { return .airpods }
        switch major {
        case 0x01: return .computer
        case 0x02: return .phone
        case 0x04:
            // 音频：0x05 音箱，其余（耳机、头戴、免提）都当耳机。
            return minor == 0x05 || minor == 0x07 ? .speaker : .headphones
        case 0x05:
            if minor & 0x0F == 0x01 || minor & 0x0F == 0x02 { return .gamepad }
            if minor & 0x10 != 0 { return .keyboard }
            if minor & 0x20 != 0 { return .mouse }
            return .other
        case 0x07: return .watch
        default:
            if lower.contains("keyboard") || lower.contains("键盘") { return .keyboard }
            if lower.contains("mouse") || lower.contains("trackpad") || lower.contains("鼠标") { return .mouse }
            if lower.contains("buds") || lower.contains("耳机") || lower.contains("headphone") { return .headphones }
            return .other
        }
    }

    /// 是否需要提示「电量低」：从阈值以上降到阈值以下时提示一次；降到 10% 以下再提示一次。
    static func shouldWarnLowBattery(previous: Int?, current: Int?, threshold: Int) -> Bool {
        guard threshold > 0, let current, current <= threshold else { return false }
        // 第一次读到电量（刚连上）时由「已连接」提示一并说明，这里不重复。
        guard let previous else { return false }
        if previous > threshold { return true }
        return previous > 10 && current <= 10
    }
}

/// 读取已配对的蓝牙设备。
///
/// 电量来自系统蓝牙框架里设备对象的电量属性（batteryPercentSingle / Left / Right / Case）。
/// 这些属性没有写进公开文档，但「控制中心」显示的就是它们；读之前先确认设备对象有这个方法，
/// 没有时当作没有电量，不会崩溃。AirPods、Beats、妙控键盘鼠标，以及通过免提协议报告电量的第三方耳机都能读到。
enum BluetoothReader {
    static func pairedDevices() -> [BluetoothDevice] {
        guard let list = IOBluetoothDevice.pairedDevices() as? [IOBluetoothDevice] else { return [] }
        var out: [BluetoothDevice] = []
        var seen = Set<String>()
        for device in list {
            let address = device.addressString ?? ""
            let name = device.name ?? device.nameOrAddress ?? "蓝牙设备"
            let id = address.isEmpty ? name : address
            // 同一台设备有时会以经典蓝牙和低功耗两种身份各出现一次。
            guard seen.insert(id).inserted else { continue }
            let connected = device.isConnected()
            out.append(BluetoothDevice(
                id: id,
                name: name,
                kind: BluetoothDevice.kind(name: name, major: device.deviceClassMajor, minor: device.deviceClassMinor),
                connected: connected,
                single: connected ? percent(device, "batteryPercentSingle") : nil,
                left: connected ? percent(device, "batteryPercentLeft") : nil,
                right: connected ? percent(device, "batteryPercentRight") : nil,
                caseLevel: connected ? percent(device, "batteryPercentCase") : nil
            ))
        }
        return out
    }

    /// 0 表示未知；只接受 1–100。
    private static func percent(_ device: IOBluetoothDevice, _ key: String) -> Int? {
        guard device.responds(to: NSSelectorFromString(key)),
              let value = (device.value(forKey: key) as? NSNumber)?.intValue,
              (1...100).contains(value) else { return nil }
        return value
    }
}

/// 接收系统的「设备已连接 / 已断开」通知（回调在主线程）。
final class BluetoothConnectionObserver: NSObject {
    var onChange: (() -> Void)?
    private var connectNotification: IOBluetoothUserNotification?
    private var disconnectNotifications: [String: IOBluetoothUserNotification] = [:]

    func start() {
        connectNotification = IOBluetoothDevice.register(forConnectNotifications: self, selector: #selector(connected(_:device:)))
    }

    func stop() {
        connectNotification?.unregister()
        connectNotification = nil
        disconnectNotifications.values.forEach { $0.unregister() }
        disconnectNotifications.removeAll()
    }

    @objc private func connected(_ notification: IOBluetoothUserNotification, device: IOBluetoothDevice) {
        let id = device.addressString ?? device.name ?? ""
        if disconnectNotifications[id] == nil,
           let watch = device.register(forDisconnectNotification: self, selector: #selector(disconnected(_:device:))) {
            disconnectNotifications[id] = watch
        }
        onChange?()
    }

    @objc private func disconnected(_ notification: IOBluetoothUserNotification, device: IOBluetoothDevice) {
        let id = device.addressString ?? device.name ?? ""
        disconnectNotifications.removeValue(forKey: id)?.unregister()
        onChange?()
    }
}
