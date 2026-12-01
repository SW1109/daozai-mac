import Foundation
import IOKit
import IOKit.hid

/// 只在 BluetoothService 的串行队列上使用：
/// 1. 读取罗技全系 2.4G 接收器（Bolt / Unifying / LIGHTSPEED / POWERPLAY / Nano）及罗技有线/双模鼠标 HID++ 2.0 电量与充电状态；
/// 2. 只读枚举微软、小米、雷蛇、赛睿、华硕 ROG、海盗船、HyperX、Keychron、ATK、VGN、迈从、雷柏、漫步者、RK 等常见大牌 2.4G 接收器与外接有线鼠标/键盘。
final class WirelessReceiverReader: @unchecked Sendable {
    struct BatteryReading: Equatable {
        var percent: Int
        var charging: Bool
    }

    static let logitechVendorID = 0x046D

    /// 罗技已知接收器 PID（同步上游 builtin-usb-receivers.json）。
    static let logitechReceiverNames: [Int: String] = [
        0xC548: "罗技 Bolt",
        0xC52B: "罗技 Unifying",
        0xC532: "罗技 Unifying",
        0xC539: "罗技 LIGHTSPEED",
        0xC53D: "罗技 LIGHTSPEED",
        0xC53F: "罗技 LIGHTSPEED",
        0xC541: "罗技 LIGHTSPEED",
        0xC543: "罗技 LIGHTSPEED",
        0xC545: "罗技 LIGHTSPEED",
        0xC547: "罗技 LIGHTSPEED",
        0xC54D: "罗技 LIGHTSPEED",
        0xC53A: "罗技 POWERPLAY",
        0xC521: "罗技 Nano",
        0xC525: "罗技 Nano",
        0xC526: "罗技 Nano",
        0xC52E: "罗技 Nano",
        0xC52F: "罗技 Nano",
        0xC531: "罗技 Nano",
        0xC534: "罗技 Nano",
        0xC537: "罗技 Nano",
    ]

    private static func vidPidKey(_ vid: Int, _ pid: Int) -> UInt32 {
        (UInt32(vid & 0xFFFF) << 16) | UInt32(pid & 0xFFFF)
    }

    /// 常见大牌非罗技 2.4G 无线接收器表（同步上游 40 款接收器并补充常见大牌无线接收器）。
    static let knownReceivers: [UInt32: (name: String, kind: BluetoothDevice.Kind)] = [
        // 微软 / 小米
        vidPidKey(0x2717, 0x5055): ("小米无线键鼠套装 2", .receiver),
        vidPidKey(0x045E, 0x07A5): ("微软无线接收器", .receiver),
        vidPidKey(0x045E, 0x07B2): ("微软无线接收器", .receiver),
        // ATK / VGN / RK / 迈从 / 雷柏 / 英菲克 / 新盟 / 飞智 / 漫步者 / CompX / Sonix
        vidPidKey(0x373B, 0x12E9): ("ATK A9 Mini+ 2.4G 接收器", .mouse),
        vidPidKey(0x373B, 0x11D9): ("ATK 8K 2.4G 接收器", .mouse),
        vidPidKey(0x373B, 0x1278): ("ATK 8K 2.4G 接收器", .mouse),
        vidPidKey(0x258A, 0x01BB): ("RK R87 Pro 2.4G 接收器", .keyboard),
        vidPidKey(0x391D, 0x1A01): ("VGN 蜻蜓 3 SE 2.4G 接收器", .mouse),
        vidPidKey(0x391D, 0x2A06): ("VGN V87 Pro V2 2.4G 接收器", .keyboard),
        vidPidKey(0x37D7, 0x2501): ("飞智 APEX5 接收器", .gamepad),
        vidPidKey(0x1D57, 0xFA65): ("2.4G 无线鼠标接收器", .mouse),
        vidPidKey(0x3554, 0xFA09): ("CompX 2.4G 键盘接收器", .keyboard),
        vidPidKey(0x3151, 0x5045): ("新盟 ZERO1 Pro 2.4G 接收器", .keyboard),
        vidPidKey(0x24AE, 0x1417): ("雷柏 VT3 MAX 2.4G 接收器", .mouse),
        vidPidKey(0x24AE, 0x1466): ("雷柏 VT9 V2 2.4G 接收器", .mouse),
        vidPidKey(0x3837, 0x1001): ("迈从 K7 Ultra 2.4G 接收器", .mouse),
        vidPidKey(0x7768, 0x642C): ("英菲克 IN9 星闪接收器", .mouse),
        vidPidKey(0x0C45, 0xFEFE): ("Sonix 2.4G 键盘接收器", .keyboard),
        vidPidKey(0x320F, 0x7063): ("漫步者 HECATE G4M PRO 2.4G 接收器", .mouse),
        vidPidKey(0x35BB, 0xA009): ("漫步者 HECATE G2 Wireless 7.1 2.4G 接收器", .headphones),
        // 雷蛇 Razer 常见 HyperSpeed / 无线接收器
        vidPidKey(0x1532, 0x008F): ("雷蛇 HyperSpeed 无线接收器", .mouse),
        vidPidKey(0x1532, 0x0090): ("雷蛇无线鼠标接收器", .mouse),
        vidPidKey(0x1532, 0x009B): ("雷蛇 HyperSpeed 4K 接收器", .mouse),
        vidPidKey(0x1532, 0x00B3): ("雷蛇 HyperPolling 无线接收器", .mouse),
        vidPidKey(0x1532, 0x00B7): ("雷蛇 DeathAdder V3 Pro 接收器", .mouse),
        vidPidKey(0x1532, 0x00C0): ("雷蛇 Viper V3 Pro 接收器", .mouse),
        // 赛睿 SteelSeries
        vidPidKey(0x1038, 0x1830): ("赛睿 Aerox 3 Wireless 接收器", .mouse),
        vidPidKey(0x1038, 0x183A): ("赛睿 Rival 3 Wireless 接收器", .mouse),
        vidPidKey(0x1038, 0x1852): ("赛睿 Aerox 5 Wireless 接收器", .mouse),
        vidPidKey(0x1038, 0x12D7): ("赛睿 Arctis Nova 无线接收器", .headphones),
        // 华硕 ROG
        vidPidKey(0x0B05, 0x1ACE): ("华硕 ROG Omni 无线接收器", .receiver),
        vidPidKey(0x0B05, 0x1A68): ("华硕 ROG Harpe Ace 接收器", .mouse),
        vidPidKey(0x0B05, 0x1AD3): ("华硕 ROG 降临 TWS 接收器", .headphones),
        vidPidKey(0x0B05, 0x1AFA): ("华硕 ROG Delta II 接收器", .headphones),
        // 海盗船 Corsair / HyperX / Keychron
        vidPidKey(0x1B1C, 0x1B66): ("海盗船 SLIPSTREAM 无线接收器", .receiver),
        vidPidKey(0x1B1C, 0x1BA8): ("海盗船 SLIPSTREAM 无线接收器", .receiver),
        vidPidKey(0x03F0, 0x0A93): ("HyperX 无线耳机接收器", .headphones),
        vidPidKey(0x0951, 0x1727): ("HyperX 无线接收器", .receiver),
        vidPidKey(0x3434, 0xD030): ("Keychron 2.4G 无线接收器", .receiver),
    ]

    /// 常见外设品牌 VID 中文名称。
    static let vendorNames: [Int: String] = [
        0x046D: "罗技",
        0x1532: "雷蛇",
        0x1038: "赛睿",
        0x1B1C: "海盗船",
        0x0B05: "华硕 ROG",
        0x05AC: "Apple",
        0x045E: "微软",
        0x2717: "小米",
        0x24AE: "雷柏",
        0x046A: "Cherry",
        0x3434: "Keychron",
        0x03F0: "HyperX",
        0x0951: "HyperX",
        0x391D: "VGN",
        0x373B: "ATK",
        0x3837: "迈从",
        0x320F: "漫步者",
        0x35BB: "漫步者",
        0x258A: "RK",
        0x37D7: "飞智",
        0x7768: "英菲克",
        0x3151: "新盟",
    ]

    static func batteryPercentage(from response: [UInt8]) -> Int? {
        batteryStatus(from: response)?.percent
    }

    static func batteryStatus(from response: [UInt8]) -> BatteryReading? {
        guard response.count >= 3, response[2] <= 4, (1...100).contains(response[0]) else { return nil }
        // HID++ 0x1004 / 0x1000 状态字：1=充电中，2=快充/充近满，3=充满
        let charging = response[2] == 1 || response[2] == 2
        return BatteryReading(percent: Int(response[0]), charging: charging)
    }

    /// HID++ 0x1001 电池电压报告（大端毫伏 + 状态字）换算为电量百分比与充电状态。
    static func batteryFromVoltage(_ response: [UInt8]) -> BatteryReading? {
        guard response.count >= 3 else { return nil }
        let mv = (Int(response[0]) << 8) | Int(response[1])
        guard (2500...5000).contains(mv) else { return nil }
        let flags = response[2]
        let externalPower = (flags & 0x80) != 0
        let status = flags & 0x07
        let charging = externalPower && (status == 1 || status == 2)
        // 标准单节锂电放电电压曲线（毫伏 -> 百分比）。
        let curve: [(mv: Int, pct: Int)] = [
            (4186, 100), (4067, 90), (3989, 80), (3922, 70),
            (3859, 60), (3811, 50), (3778, 40), (3751, 30),
            (3717, 20), (3671, 10), (3500, 1),
        ]
        if mv >= curve[0].mv {
            return BatteryReading(percent: 100, charging: charging)
        }
        if mv <= curve[curve.count - 1].mv {
            return BatteryReading(percent: 1, charging: charging)
        }
        for i in 0..<(curve.count - 1) {
            let high = curve[i]
            let low = curve[i + 1]
            if mv >= low.mv {
                let ratio = Double(mv - low.mv) / Double(high.mv - low.mv)
                let pct = low.pct + Int((ratio * Double(high.pct - low.pct)).rounded())
                return BatteryReading(percent: min(max(pct, 1), 100), charging: charging)
            }
        }
        return BatteryReading(percent: 1, charging: charging)
    }

    private struct CachedReading {
        let at: TimeInterval
        let devices: [BluetoothDevice]
    }

    private var readings: [UInt64: CachedReading] = [:]

    func devices(includeExternal: Bool = true) -> [BluetoothDevice] {
        guard includeExternal else {
            readings.removeAll()
            return []
        }

        let now = ProcessInfo.processInfo.systemUptime
        var current: [UInt64: CachedReading] = [:]
        var found: [BluetoothDevice] = []
        var handledLocations = Set<UInt64>()

        // 1. 罗技 HID++ 2.0 接收器与有线/双模直连外设（同时匹配 Usage 2 与 Usage 1，按物理端口去重优先 Usage 2）。
        let logitechCandidates = collectLogitechCandidates()
        for candidate in logitechCandidates {
            handledLocations.insert(candidate.locationKey)
            let reading: CachedReading
            if let cached = readings[candidate.registryID], now - cached.at < 45 {
                reading = cached
            } else {
                let rows = probeLogitech(candidate)
                reading = CachedReading(at: now, devices: rows)
            }
            current[candidate.registryID] = reading
            found += reading.devices
        }
        readings = current

        // 2. 其他主流大牌 2.4G 无线接收器与外接有线鼠标/键盘（只读属性枚举，不打开标准鼠标键盘句柄）。
        found += collectGenericExternalUSB(excludingLocations: handledLocations)
        return found
    }

    private struct LogitechCandidate {
        let device: IOHIDDevice
        let registryID: UInt64
        let locationKey: UInt64
        let pid: Int
        let usage: Int
        let productName: String
    }

    private func collectLogitechCandidates() -> [LogitechCandidate] {
        let manager = IOHIDManagerCreate(kCFAllocatorDefault, IOOptionBits(kIOHIDOptionsTypeNone))
        let match: [String: Any] = [
            kIOHIDVendorIDKey: Self.logitechVendorID,
            kIOHIDTransportKey: kIOHIDTransportUSBValue,
            kIOHIDPrimaryUsagePageKey: 0xFF00,
        ]
        IOHIDManagerSetDeviceMatching(manager, match as CFDictionary)
        let devices = (IOHIDManagerCopyDevices(manager) as? Set<IOHIDDevice>) ?? []
        var byLocation: [UInt64: LogitechCandidate] = [:]
        for device in devices {
            let usage = (IOHIDDeviceGetProperty(device, kIOHIDPrimaryUsageKey as CFString) as? NSNumber)?.intValue ?? 0
            guard usage == 1 || usage == 2 else { continue }
            let service = IOHIDDeviceGetService(device)
            var registryID: UInt64 = 0
            guard IORegistryEntryGetRegistryEntryID(service, &registryID) == KERN_SUCCESS,
                  let pid = (IOHIDDeviceGetProperty(device, kIOHIDProductIDKey as CFString) as? NSNumber)?.intValue else { continue }
            let loc = (IOHIDDeviceGetProperty(device, kIOHIDLocationIDKey as CFString) as? NSNumber)?.uint64Value ?? registryID
            let name = ((IOHIDDeviceGetProperty(device, kIOHIDProductKey as CFString) as? String) ?? "罗技设备")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let candidate = LogitechCandidate(device: device, registryID: registryID, locationKey: loc, pid: pid, usage: usage, productName: name)
            if let existing = byLocation[loc] {
                if existing.usage != 2 && usage == 2 {
                    byLocation[loc] = candidate
                }
            } else {
                byLocation[loc] = candidate
            }
        }
        return Array(byLocation.values)
    }

    private func probeLogitech(_ candidate: LogitechCandidate) -> [BluetoothDevice] {
        let identifier = "usb-logitech:\(candidate.registryID)"
        if let receiverName = Self.logitechReceiverNames[candidate.pid] {
            let peripherals = HIDPPReceiver(candidate.device)?.readPeripherals(receiverID: identifier, receiverName: receiverName) ?? []
            if !peripherals.isEmpty { return peripherals }
            return [
                BluetoothDevice(
                    id: identifier,
                    name: receiverName + " 接收器",
                    kind: .receiver,
                    connected: true,
                    connection: .receiver(receiverName),
                    receiver: receiverName
                )
            ]
        }

        // 有线或双模直连罗技设备（如 G502 LIGHTSPEED 有线连接）：仅探测直连槽位 0xFF。
        let direct = HIDPPReceiver(candidate.device)?.readDirectDevice(
            id: identifier,
            fallbackName: candidate.productName.isEmpty ? "罗技外设" : candidate.productName
        )
        if let direct { return [direct] }
        let fallbackName = candidate.productName.isEmpty ? "罗技外设" : candidate.productName
        return [
            BluetoothDevice(
                id: identifier,
                name: fallbackName,
                kind: BluetoothDevice.kind(name: fallbackName, major: 0, minor: 0),
                connected: true,
                connection: .wired("罗技")
            )
        ]
    }

    private struct GenericUSBGroup {
        let key: String
        let vid: Int
        let pid: Int
        var name: String
        var kind: BluetoothDevice.Kind
        var receiverName: String?
        var battery: Int?
    }

    private func collectGenericExternalUSB(excludingLocations: Set<UInt64>) -> [BluetoothDevice] {
        let manager = IOHIDManagerCreate(kCFAllocatorDefault, IOOptionBits(kIOHIDOptionsTypeNone))
        IOHIDManagerSetDeviceMatching(manager, [kIOHIDTransportKey: kIOHIDTransportUSBValue] as CFDictionary)
        let devices = (IOHIDManagerCopyDevices(manager) as? Set<IOHIDDevice>) ?? []

        var groups: [String: GenericUSBGroup] = [:]
        for device in devices {
            if (IOHIDDeviceGetProperty(device, kIOHIDBuiltInKey as CFString) as? NSNumber)?.boolValue == true {
                continue
            }
            let vid = (IOHIDDeviceGetProperty(device, kIOHIDVendorIDKey as CFString) as? NSNumber)?.intValue ?? 0
            let pid = (IOHIDDeviceGetProperty(device, kIOHIDProductIDKey as CFString) as? NSNumber)?.intValue ?? 0
            guard vid != 0 else { continue }

            let service = IOHIDDeviceGetService(device)
            var registryID: UInt64 = 0
            _ = IORegistryEntryGetRegistryEntryID(service, &registryID)
            let loc = (IOHIDDeviceGetProperty(device, kIOHIDLocationIDKey as CFString) as? NSNumber)?.uint64Value ?? 0
            if loc != 0 && excludingLocations.contains(loc) {
                continue
            }

            let rawName = ((IOHIDDeviceGetProperty(device, kIOHIDProductKey as CFString) as? String) ?? "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if vid == 0x05AC && (rawName.localizedCaseInsensitiveContains("Internal") || rawName.localizedCaseInsensitiveContains("Backlight")) {
                continue
            }

            let usagePage = (IOHIDDeviceGetProperty(device, kIOHIDPrimaryUsagePageKey as CFString) as? NSNumber)?.intValue ?? 0
            let usage = (IOHIDDeviceGetProperty(device, kIOHIDPrimaryUsageKey as CFString) as? NSNumber)?.intValue ?? 0
            let knownReceiver = Self.knownReceivers[Self.vidPidKey(vid, pid)]

            let detectedKind: BluetoothDevice.Kind?
            if let knownReceiver {
                detectedKind = knownReceiver.kind
            } else if usagePage == 0x01 && usage == 0x02 {
                detectedKind = .mouse
            } else if usagePage == 0x01 && usage == 0x06 {
                detectedKind = .keyboard
            } else if usagePage == 0x01 && (usage == 0x04 || usage == 0x05) {
                detectedKind = .gamepad
            } else {
                detectedKind = nil
            }
            guard let kind = detectedKind else { continue }

            let groupKey = loc != 0 ? "loc:\(loc)" : String(format: "vp:%04x:%04x:%@", vid, pid, rawName)
            let fallbackBrand = Self.vendorNames[vid]
            let displayName = knownReceiver?.name ?? (rawName.isEmpty ? "\(fallbackBrand ?? "USB") \(kind == .mouse ? "鼠标" : (kind == .keyboard ? "键盘" : "外设"))" : rawName)
            let battery = (IOHIDDeviceGetProperty(device, "BatteryPercent" as CFString) as? NSNumber)?.intValue
            let validBattery = battery.flatMap { (1...100).contains($0) ? $0 : nil }

            if var existing = groups[groupKey] {
                // 一个有线鼠标经常同时暴露鼠标(0x02)和宏键盘(0x06)接口，优先保留鼠标或接收器类型。
                if existing.kind != .mouse && kind == .mouse { existing.kind = .mouse }
                if existing.receiverName == nil, let r = knownReceiver?.name { existing.receiverName = r }
                existing.battery = existing.battery ?? validBattery
                groups[groupKey] = existing
            } else {
                groups[groupKey] = GenericUSBGroup(
                    key: groupKey,
                    vid: vid,
                    pid: pid,
                    name: displayName,
                    kind: kind,
                    receiverName: knownReceiver?.name,
                    battery: validBattery
                )
            }
        }

        return groups.values.map { group in
            let connection: BluetoothDevice.Connection
            if let receiverName = group.receiverName {
                connection = .receiver(receiverName)
            } else {
                connection = .wired(Self.vendorNames[group.vid])
            }
            return BluetoothDevice(
                id: "usb-hid:\(group.key)",
                name: group.name,
                kind: group.kind,
                connected: true,
                single: group.battery,
                connection: connection,
                receiver: group.receiverName
            )
        }
    }
}

/// Logitech HID++ 2.0 的只读能力查询。20 字节的长报告中，前三个地址字段分别是槽位、功能索引、函数与软件 ID。
private final class HIDPPReceiver {
    private static let reportID: UInt8 = 0x11
    private static let reportSize = 20
    private let device: IOHIDDevice
    private let input: UnsafeMutablePointer<UInt8>
    private let runLoop: CFRunLoop
    private var sequence = UInt8.random(in: 8...15)
    private var expected: (slot: UInt8, feature: UInt8, command: UInt8)?
    private var result: [UInt8]?
    private var received = false

    init?(_ device: IOHIDDevice) {
        let options = IOOptionBits(kIOHIDOptionsTypeNone)
        guard IOHIDDeviceOpen(device, options) == kIOReturnSuccess else { return nil }
        self.device = device
        input = .allocate(capacity: Self.reportSize)
        runLoop = CFRunLoopGetCurrent()
        IOHIDDeviceRegisterInputReportCallback(device, input, Self.reportSize, { context, status, _, _, reportID, bytes, length in
            guard status == kIOReturnSuccess, let context, (reportID == 0x10 || reportID == 0x11),
                  (1...20).contains(length) else { return }
            let receiver = Unmanaged<HIDPPReceiver>.fromOpaque(context).takeUnretainedValue()
            var report = Array(UnsafeBufferPointer(start: bytes, count: length))
            // IOHID 可单独传入 report ID，按报告长度统一成带编号的格式。
            if (reportID == 0x10 && length == 6) || (reportID == 0x11 && length == 19) {
                report.insert(UInt8(reportID), at: 0)
            }
            receiver.handle(report)
        }, Unmanaged.passUnretained(self).toOpaque())
        IOHIDDeviceScheduleWithRunLoop(device, runLoop, CFRunLoopMode.defaultMode.rawValue)
    }

    deinit {
        IOHIDDeviceUnscheduleFromRunLoop(device, runLoop, CFRunLoopMode.defaultMode.rawValue)
        IOHIDDeviceRegisterInputReportCallback(device, input, Self.reportSize, nil, nil)
        IOHIDDeviceClose(device, IOOptionBits(kIOHIDOptionsTypeNone))
        input.deallocate()
    }

    private func handle(_ response: [UInt8]) {
        guard let expected, response.count >= 7, response[1] == expected.slot else { return }
        if response[2] == expected.feature && response[3] == expected.command {
            result = Array(response.dropFirst(4))
            received = true
        } else if (response[2] == 0xFF || response[2] == 0x8F),
                  response[3] == expected.feature, response[4] == expected.command {
            received = true
        }
    }

    private func request(slot: UInt8, feature: UInt8, function: UInt8, parameters: [UInt8] = []) -> [UInt8]? {
        sequence = sequence == 15 ? 8 : sequence + 1
        let command = function << 4 | sequence
        expected = (slot, feature, command)
        result = nil
        received = false
        defer { expected = nil }
        var report = [Self.reportID, slot, feature, command] + parameters
        report += Array(repeating: 0, count: Self.reportSize - report.count)
        let status = report.withUnsafeBufferPointer { bytes in
            IOHIDDeviceSetReport(device, kIOHIDReportTypeOutput, CFIndex(Self.reportID), bytes.baseAddress!, bytes.count)
        }
        guard status == kIOReturnSuccess else { return nil }
        let deadline = ProcessInfo.processInfo.systemUptime + 0.16
        while !received {
            let remaining = deadline - ProcessInfo.processInfo.systemUptime
            guard remaining > 0 else { break }
            CFRunLoopRunInMode(.defaultMode, min(remaining, 0.04), true)
        }
        return result
    }

    private func index(_ feature: UInt16, slot: UInt8) -> UInt8? {
        let parameters = [UInt8(feature >> 8), UInt8(truncatingIfNeeded: feature)]
        guard let value = request(slot: slot, feature: 0, function: 0, parameters: parameters)?.first,
              value != 0 else { return nil }
        return value
    }

    private func battery(slot: UInt8) -> WirelessReceiverReader.BatteryReading? {
        for (feature, function): (UInt16, UInt8) in [(0x1004, 1), (0x1000, 0)] {
            guard let index = index(feature, slot: slot),
                  let response = request(slot: slot, feature: index, function: function),
                  let reading = WirelessReceiverReader.batteryStatus(from: response) else { continue }
            return reading
        }
        if let index = index(0x1001, slot: slot),
           let response = request(slot: slot, feature: index, function: 0),
           let reading = WirelessReceiverReader.batteryFromVoltage(response) {
            return reading
        }
        return nil
    }

    private func name(slot: UInt8) -> String? {
        guard let index = index(0x0005, slot: slot),
              let length = request(slot: slot, feature: index, function: 0)?.first,
              (1...48).contains(length) else { return nil }
        var bytes: [UInt8] = []
        while bytes.count < Int(length) {
            guard let portion = request(slot: slot, feature: index, function: 1, parameters: [UInt8(bytes.count)]),
                  !portion.isEmpty else { return nil }
            bytes += portion.prefix(Int(length) - bytes.count)
        }
        let name = String(decoding: bytes, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        return name.isEmpty ? nil : name
    }

    func readPeripherals(receiverID: String, receiverName: String) -> [BluetoothDevice] {
        var devices: [BluetoothDevice] = []
        for slot: UInt8 in 1...6 {
            guard let protocolVersion = request(slot: slot, feature: 0, function: 1, parameters: [0, 0, 0x5A]),
                  protocolVersion.count >= 3, protocolVersion[0] >= 2, protocolVersion[2] == 0x5A else { continue }
            let name = name(slot: slot) ?? "\(receiverName) · 设备 \(slot)"
            let reading = battery(slot: slot)
            devices.append(BluetoothDevice(
                id: "\(receiverID):\(slot)",
                name: name,
                kind: BluetoothDevice.kind(name: name, major: 0, minor: 0),
                connected: true,
                single: reading?.percent,
                charging: reading?.charging ?? false,
                connection: .receiver(receiverName),
                receiver: receiverName
            ))
        }
        return devices
    }

    func readDirectDevice(id: String, fallbackName: String) -> BluetoothDevice? {
        let slot: UInt8 = 0xFF
        guard let protocolVersion = request(slot: slot, feature: 0, function: 1, parameters: [0, 0, 0x5A]),
              protocolVersion.count >= 3, protocolVersion[0] >= 2, protocolVersion[2] == 0x5A else { return nil }
        let name = name(slot: slot) ?? fallbackName
        let reading = battery(slot: slot)
        return BluetoothDevice(
            id: id,
            name: name,
            kind: BluetoothDevice.kind(name: name, major: 0, minor: 0),
            connected: true,
            single: reading?.percent,
            charging: reading?.charging ?? false,
            connection: .wired("罗技")
        )
    }
}
