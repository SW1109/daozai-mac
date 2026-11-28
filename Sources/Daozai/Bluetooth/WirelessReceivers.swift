import Foundation
import IOKit.hid

/// 只在 BluetoothService 的串行队列上使用。仅访问已知接收器的 HID++ 长报告集合。
final class WirelessReceiverReader: @unchecked Sendable {
    private static let receiverNames: [Int: String] = [
        0xC548: "罗技 Bolt",
        0xC52B: "罗技 Unifying",
        0xC532: "罗技 Unifying",
        0xC547: "罗技 LIGHTSPEED",
    ]

    static func batteryPercentage(from response: [UInt8]) -> Int? {
        guard response.count >= 3, response[2] <= 4, (1...100).contains(response[0]) else { return nil }
        return Int(response[0])
    }

    private struct CachedReading {
        let at: TimeInterval
        let devices: [BluetoothDevice]
    }

    private var readings: [UInt64: CachedReading] = [:]

    func devices() -> [BluetoothDevice] {
        let manager = IOHIDManagerCreate(kCFAllocatorDefault, IOOptionBits(kIOHIDOptionsTypeNone))
        let match: [String: Any] = [
            kIOHIDVendorIDKey: 0x046D,
            kIOHIDTransportKey: kIOHIDTransportUSBValue,
            kIOHIDPrimaryUsagePageKey: 0xFF00,
            kIOHIDPrimaryUsageKey: 2,
        ]
        IOHIDManagerSetDeviceMatching(manager, match as CFDictionary)
        let devices = (IOHIDManagerCopyDevices(manager) as? Set<IOHIDDevice>) ?? []
        let now = ProcessInfo.processInfo.systemUptime
        var current: [UInt64: CachedReading] = [:]
        var found: [BluetoothDevice] = []
        for device in devices {
            let service = IOHIDDeviceGetService(device)
            var registryID: UInt64 = 0
            guard IORegistryEntryGetRegistryEntryID(service, &registryID) == KERN_SUCCESS,
                  let product = IOHIDDeviceGetProperty(device, kIOHIDProductIDKey as CFString) as? NSNumber,
                  let receiverName = Self.receiverNames[product.intValue] else { continue }

            let reading: CachedReading
            if let cached = readings[registryID], now - cached.at < 45 {
                reading = cached
            } else {
                let identifier = "usb-receiver:\(registryID)"
                let session = HIDPPReceiver(device)
                let peripherals = session?.readPeripherals(receiverID: identifier, receiverName: receiverName) ?? []
                let rows = peripherals.isEmpty ? [
                    BluetoothDevice(id: identifier, name: receiverName + " 接收器", kind: .receiver,
                                    connected: true, receiver: receiverName)
                ] : peripherals
                reading = CachedReading(at: now, devices: rows)
            }
            current[registryID] = reading
            found += reading.devices
        }
        readings = current
        return found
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

    private func battery(slot: UInt8) -> Int? {
        // 只展示设备明确报告的百分比。粗略电量等级与电压没有统一的换算关系。
        for (feature, function): (UInt16, UInt8) in [(0x1004, 1), (0x1000, 0)] {
            guard let index = index(feature, slot: slot),
                  let response = request(slot: slot, feature: index, function: function),
                  let percent = WirelessReceiverReader.batteryPercentage(from: response) else { continue }
            return percent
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
            devices.append(BluetoothDevice(id: "\(receiverID):\(slot)", name: name,
                                           kind: BluetoothDevice.kind(name: name, major: 0, minor: 0),
                                           connected: true, single: battery(slot: slot), receiver: receiverName))
        }
        return devices
    }
}
