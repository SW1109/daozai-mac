import Foundation
import IOBluetooth
import IOKit
import IOKit.ps

/// 一个已连接的蓝牙、2.4G 接收器或有线外设及其电量。电量为 nil 表示设备没有报告（或者报告的是 0，即未知）。
struct BluetoothDevice: Identifiable, Equatable, Sendable {
    enum Connection: Equatable, Sendable {
        case bluetooth
        /// 2.4G USB 接收器（附带接收器或品牌名）。
        case receiver(String)
        /// 有线 USB 直连（附带可选品牌名）。
        case wired(String?)
    }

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
    var charging: Bool = false
    var connection: Connection = .bluetooth
    var receiver: String? = nil

    var isExternalUSB: Bool {
        if receiver != nil { return true }
        switch connection {
        case .bluetooth: return false
        case .receiver, .wired: return true
        }
    }

    var connectionLabel: String? {
        switch connection {
        case .bluetooth:
            return receiver.map { $0 + " · 2.4G 接收器" }
        case .receiver(let label):
            return label.contains("接收器") ? label : label + " · 2.4G 接收器"
        case .wired(let brand):
            if let brand, !brand.isEmpty { return "\(brand) · 有线连接" }
            return "有线连接"
        }
    }

    var hasBattery: Bool { single != nil || left != nil || right != nil || caseLevel != nil }

    /// 判断「电量低」用的数值：耳机取左右里低的那个，不看充电盒。
    var lowest: Int? {
        let values = [single, left, right].compactMap { $0 }
        return values.min()
    }

    /// 「L 80% · R 75% · 盒 50%」「60%」「100% · 充电中」。
    var batterySummary: String? {
        var parts: [String] = []
        if let single { parts.append("\(single)%") }
        if let left { parts.append("左 \(left)%") }
        if let right { parts.append("右 \(right)%") }
        if let caseLevel { parts.append("盒 \(caseLevel)%") }
        guard !parts.isEmpty else { return nil }
        let joined = parts.joined(separator: " · ")
        return charging ? "\(joined) · 充电中" : joined
    }

    /// 合并同一物理蓝牙设备的两条记录（经典蓝牙 + 低功耗蓝牙可能各出现一次，保留已连接状态与非空电量）。
    static func merge(_ a: BluetoothDevice, _ b: BluetoothDevice) -> BluetoothDevice {
        var out = a
        if !out.connected && b.connected { out.connected = true }
        if out.kind == .other && b.kind != .other { out.kind = b.kind }
        out.single = out.single ?? b.single
        out.left = out.left ?? b.left
        out.right = out.right ?? b.right
        out.caseLevel = out.caseLevel ?? b.caseLevel
        out.charging = out.charging || b.charging
        return out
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
            if lower.contains("mouse") || lower.contains("trackpad") || lower.contains("鼠标")
                || lower.contains("g502") || lower.contains("g pro") || lower.contains("mx master")
                || lower.contains("mx anywhere") || lower.contains("viper") || lower.contains("deathadder")
                || lower.contains("basilisk") || lower.contains("aerox") { return .mouse }
            if lower.contains("buds") || lower.contains("耳机") || lower.contains("headphone") || lower.contains("headset") { return .headphones }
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

/// 从系统电源子系统（IOKit Power Sources）读取由 `powerd` 托管的蓝牙配件电量（如 FreeBuds、AirPods、Beats 等）。
enum AccessoryPowerReader {
    struct BatteryInfo: Equatable, Sendable {
        var name: String
        var kind: BluetoothDevice.Kind
        var transport: String
        var single: Int?
        var left: Int?
        var right: Int?
        var caseLevel: Int?
        var charging: Bool

        var hasBattery: Bool {
            single != nil || left != nil || right != nil || caseLevel != nil
        }
    }

    private typealias CopyByTypeFn = @convention(c) (Int32) -> Unmanaged<CFTypeRef>?
    private static let copyByType: CopyByTypeFn? = {
        guard let handle = dlopen("/System/Library/Frameworks/IOKit.framework/IOKit", RTLD_LAZY),
              let symbol = dlsym(handle, "IOPSCopyPowerSourcesByType") else { return nil }
        return unsafeBitCast(symbol, to: CopyByTypeFn.self)
    }()

    static func readAll() -> [BatteryInfo] {
        // 4 = kIOPSSourceForAccessories，系统菜单栏蓝牙电量同源接口；若为空再回退到 0（kIOPSSourceAll）。
        var descriptions = extractDescriptions(from: copyByType?(4)?.takeRetainedValue())
        if descriptions.isEmpty {
            let fallback = copyByType?(0)?.takeRetainedValue() ?? IOPSCopyPowerSourcesInfo()?.takeRetainedValue()
            descriptions = extractDescriptions(from: fallback)
        }
        return parse(descriptions)
    }

    private static func extractDescriptions(from blob: CFTypeRef?) -> [[String: Any]] {
        guard let blob,
              let list = IOPSCopyPowerSourcesList(blob)?.takeRetainedValue() as? [CFTypeRef] else { return [] }
        return list.compactMap { item in
            IOPSGetPowerSourceDescription(blob, item)?.takeUnretainedValue() as? [String: Any]
        }
    }

    static func parse(_ descriptions: [[String: Any]]) -> [BatteryInfo] {
        var order: [String] = []
        var grouped: [String: BatteryInfo] = [:]

        for dict in descriptions {
            guard (dict["Type"] as? String) == "Accessory Source" else { continue }
            let present = (dict["Is Present"] as? NSNumber)?.boolValue ?? true
            guard present else { continue }
            guard let rawName = dict["Name"] as? String else { continue }
            let name = rawName.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !name.isEmpty else { continue }

            let isCharging = (dict["Is Charging"] as? NSNumber)?.boolValue ?? false
            var percent: Int?
            if let current = (dict["Current Capacity"] as? NSNumber)?.intValue {
                let maxCap = (dict["Max Capacity"] as? NSNumber)?.intValue ?? 100
                if maxCap > 0 {
                    let computed = maxCap == 100 ? current : Int((Double(current) / Double(maxCap) * 100.0).rounded())
                    if (0...100).contains(computed), computed > 0 || isCharging {
                        percent = computed
                    }
                }
            }

            let transport = (dict["Transport Type"] as? String) ?? ""
            let category = (dict["Accessory Category"] as? String) ?? ""
            let inferredKind = kind(name: name, category: category)
            let part = (dict["Part Identifier"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() ?? "single"
            let key = name.lowercased()

            var info = grouped[key] ?? BatteryInfo(
                name: name,
                kind: inferredKind,
                transport: transport,
                single: nil,
                left: nil,
                right: nil,
                caseLevel: nil,
                charging: false
            )
            if info.kind == .other && inferredKind != .other {
                info.kind = inferredKind
            }
            if info.transport.isEmpty && !transport.isEmpty {
                info.transport = transport
            }
            info.charging = info.charging || isCharging
            if let percent {
                switch part {
                case "left": info.left = info.left ?? percent
                case "right": info.right = info.right ?? percent
                case "case": info.caseLevel = info.caseLevel ?? percent
                default: info.single = info.single ?? percent
                }
            }
            if grouped[key] == nil { order.append(key) }
            grouped[key] = info
        }

        return order.compactMap { grouped[$0] }.filter { $0.hasBattery }
    }

    private static func kind(name: String, category: String) -> BluetoothDevice.Kind {
        let cat = category.lowercased()
        let base = BluetoothDevice.kind(name: name, major: 0, minor: 0)
        if base == .airpods || base == .airpodsPro || base == .airpodsMax { return base }
        if cat.contains("headset") || cat.contains("headphone") || cat.contains("audio") { return .headphones }
        if cat.contains("speaker") { return .speaker }
        if cat.contains("keyboard") { return .keyboard }
        if cat.contains("mouse") || cat.contains("trackpad") { return .mouse }
        if cat.contains("game") { return .gamepad }
        return base
    }
}

/// 读取已配对的蓝牙设备。
///
/// 电量优先来自系统蓝牙框架设备对象的电量属性（batteryPercentSingle / Combined / Left / Right / Case / headsetBattery），
/// 其次从系统电源子系统 `AccessoryPowerReader` 同步菜单栏同源配件电量（覆盖 HUAWEI FreeBuds 等不经由 IOBluetooth 上报电量的耳机），
/// 并按地址合并经典蓝牙与低功耗身份，最后从 IORegistry 补充低功耗蓝牙键鼠的 BatteryPercent。
enum BluetoothReader {
    static func pairedDevices() -> [BluetoothDevice] {
        guard let list = IOBluetoothDevice.pairedDevices() as? [IOBluetoothDevice] else { return [] }
        let accessories = AccessoryPowerReader.readAll()
        let accessoryByName = Dictionary(accessories.map { ($0.name.lowercased(), $0) }, uniquingKeysWith: { first, _ in first })
        var matchedAccessoryKeys = Set<String>()
        let hidBatteries = ioRegistryBluetoothBatteries()
        var byID: [String: Int] = [:]
        var out: [BluetoothDevice] = []
        for device in list {
            let address = (device.addressString ?? "").lowercased()
            let name = device.name ?? device.nameOrAddress ?? "蓝牙设备"
            let id = address.isEmpty ? name : address
            let connected = device.isConnected()
            if connected, device.responds(to: NSSelectorFromString("updateFromServer")) {
                _ = device.perform(NSSelectorFromString("updateFromServer"))
            }
            var single = connected ? (percent(device, "batteryPercentSingle")
                                      ?? percent(device, "batteryPercentCombined")
                                      ?? percent(device, "headsetBattery")) : nil
            var left = connected ? percent(device, "batteryPercentLeft") : nil
            var right = connected ? percent(device, "batteryPercentRight") : nil
            var caseLevel = connected ? percent(device, "batteryPercentCase") : nil
            var charging = false

            if connected, let acc = accessoryByName[name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()] {
                matchedAccessoryKeys.insert(acc.name.lowercased())
                charging = charging || acc.charging
                if acc.left != nil || acc.right != nil {
                    left = left ?? acc.left
                    right = right ?? acc.right
                    caseLevel = caseLevel ?? acc.caseLevel
                    if left == nil && right == nil { single = single ?? acc.single }
                } else {
                    single = single ?? acc.single
                    caseLevel = caseLevel ?? acc.caseLevel
                }
            }

            if connected, single == nil, left == nil, right == nil {
                let normAddr = normalizeAddress(address)
                single = hidBatteries.byAddress[normAddr] ?? hidBatteries.byName[name.lowercased()]
            }

            let entry = BluetoothDevice(
                id: id,
                name: name,
                kind: BluetoothDevice.kind(name: name, major: device.deviceClassMajor, minor: device.deviceClassMinor),
                connected: connected,
                single: single,
                left: left,
                right: right,
                caseLevel: caseLevel,
                charging: charging
            )
            if let existing = byID[id] {
                out[existing] = BluetoothDevice.merge(out[existing], entry)
            } else {
                byID[id] = out.count
                out.append(entry)
            }
        }
        // 兜底：补充系统配件电源里有电量但未在经典配对列表中出现的蓝牙设备（如部分纯 BLE 耳机/外设）。
        for acc in accessories {
            let key = acc.name.lowercased()
            guard !matchedAccessoryKeys.contains(key),
                  acc.transport.lowercased().contains("bluetooth"),
                  acc.hasBattery else { continue }
            let id = "acc-\(key)"
            guard byID[id] == nil else { continue }
            byID[id] = out.count
            out.append(BluetoothDevice(
                id: id,
                name: acc.name,
                kind: acc.kind,
                connected: true,
                single: acc.single,
                left: acc.left,
                right: acc.right,
                caseLevel: acc.caseLevel,
                charging: acc.charging
            ))
        }
        return out
    }

    private static func normalizeAddress(_ raw: String) -> String {
        raw.lowercased().replacingOccurrences(of: "-", with: ":")
    }

    /// 从 IORegistry 读取系统已解析的低功耗蓝牙（BLE）键鼠电量（AppleDeviceManagementHIDEventService）。
    private static func ioRegistryBluetoothBatteries() -> (byAddress: [String: Int], byName: [String: Int]) {
        var byAddress: [String: Int] = [:]
        var byName: [String: Int] = [:]
        var iterator: io_iterator_t = 0
        guard let matching = IOServiceMatching("AppleDeviceManagementHIDEventService"),
              IOServiceGetMatchingServices(kIOMainPortDefault, matching, &iterator) == KERN_SUCCESS else {
            return (byAddress, byName)
        }
        defer { IOObjectRelease(iterator) }
        var service = IOIteratorNext(iterator)
        while service != 0 {
            defer {
                IOObjectRelease(service)
                service = IOIteratorNext(iterator)
            }
            guard let batteryNum = IORegistryEntryCreateCFProperty(service, "BatteryPercent" as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() as? NSNumber else {
                continue
            }
            let level = batteryNum.intValue
            guard (1...100).contains(level) else { continue }
            if let addr = IORegistryEntryCreateCFProperty(service, "DeviceAddress" as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() as? String, !addr.isEmpty {
                byAddress[normalizeAddress(addr)] = level
            }
            if let product = IORegistryEntryCreateCFProperty(service, "Product" as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() as? String, !product.isEmpty {
                byName[product.lowercased()] = level
            }
        }
        return (byAddress, byName)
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
