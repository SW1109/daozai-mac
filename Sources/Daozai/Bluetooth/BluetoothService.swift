import Combine
import Foundation

/// 蓝牙设备与电量：连接 / 断开时提示，电量低时提醒。
@MainActor
final class BluetoothService: ObservableObject {
    struct Disconnection: Identifiable, Equatable {
        var id: String
        var name: String
        var kind: BluetoothDevice.Kind
        var at: Date
    }

    /// 已连接的设备（有电量的排前面）。
    @Published private(set) var connected: [BluetoothDevice] = []
    /// 本次运行里最近断开的设备，最多 3 个（对应岛仔的「断开记录」）。
    @Published private(set) var recentlyDisconnected: [Disconnection] = []
    @Published private(set) var ready = false

    enum Event {
        case connected(BluetoothDevice)
        case disconnected(BluetoothDevice)
        case lowBattery(BluetoothDevice, Int)
    }

    var onEvent: ((Event) -> Void)?
    var lowBatteryThreshold: () -> Int = { 20 }
    var includeExternalPeripherals: () -> Bool = { true }

    private let queue = DispatchQueue(label: "daozai.bluetooth", qos: .utility)
    private let observer = BluetoothConnectionObserver()
    private let receivers = WirelessReceiverReader()
    private var timer: Timer?
    private var reading = false
    private var pending = false
    private var known: [String: BluetoothDevice] = [:]
    /// 刚连上、还在等电量的设备：电量要过几秒才报上来，等到了再一起提示。
    private var awaitingBattery: [String: Date] = [:]

    func start() {
        observer.onChange = { [weak self] in
            MainActor.assumeIsolated {
                self?.poll()
                // 刚连上时电量通常还没报上来，稍后再读两次。
                DispatchQueue.main.asyncAfter(deadline: .now() + 3) { MainActor.assumeIsolated { self?.poll() } }
                DispatchQueue.main.asyncAfter(deadline: .now() + 8) { MainActor.assumeIsolated { self?.poll() } }
            }
        }
        observer.start()
        let timer = Timer(timeInterval: 15, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.poll() }
        }
        timer.tolerance = 3
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
        poll()
    }

    func stop() {
        observer.stop()
        timer?.invalidate()
        timer = nil
    }

    func poll() {
        guard !reading else {
            pending = true
            return
        }
        reading = true
        // IOBluetooth 的 XPC 属性刷新依赖主 RunLoop，在主线程同步读取耗时不足 1 ms；
        // 耗时且阻塞 I/O 的 USB/HID++ 枚举保留在后台串行队列执行。
        let btDevices = BluetoothReader.pairedDevices()
        let receivers = receivers
        let includeExternal = includeExternalPeripherals()
        queue.async { [weak self] in
            let usbDevices = receivers.devices(includeExternal: includeExternal)
            DispatchQueue.main.async {
                MainActor.assumeIsolated { self?.apply(btDevices + usbDevices) }
            }
        }
    }

    private func apply(_ devices: [BluetoothDevice]) {
        reading = false
        let now = Date()
        let current = devices.filter { $0.connected }
        let firstRead = !ready

        if !firstRead {
            for device in current {
                let previous = known[device.id]
                if device.isExternalUSB {
                    // USB 接收器会留在线、有线设备也常驻连接，休眠的外设可能只是不回包，不弹出连接或断开提醒。
                    if !device.charging,
                       BluetoothDevice.shouldWarnLowBattery(previous: previous?.lowest, current: device.lowest, threshold: lowBatteryThreshold()),
                       let level = device.lowest {
                        onEvent?(.lowBattery(device, level))
                    }
                    continue
                }
                if previous == nil {
                    // 新连上：有电量就马上提示，没有就最多等 10 秒。
                    if device.hasBattery {
                        onEvent?(.connected(device))
                    } else {
                        awaitingBattery[device.id] = now
                    }
                } else if let since = awaitingBattery[device.id] {
                    if device.hasBattery || now.timeIntervalSince(since) > 10 {
                        awaitingBattery[device.id] = nil
                        onEvent?(.connected(device))
                    }
                } else if !device.charging,
                          BluetoothDevice.shouldWarnLowBattery(previous: previous?.lowest, current: device.lowest, threshold: lowBatteryThreshold()),
                          let level = device.lowest {
                    onEvent?(.lowBattery(device, level))
                }
            }
            for (id, device) in known where !current.contains(where: { $0.id == id }) {
                if device.isExternalUSB { continue }
                let wasAnnounced = awaitingBattery.removeValue(forKey: id) == nil
                if wasAnnounced { onEvent?(.disconnected(device)) }
                recentlyDisconnected.removeAll { $0.id == id }
                recentlyDisconnected.insert(Disconnection(id: id, name: device.name, kind: device.kind, at: now), at: 0)
                if recentlyDisconnected.count > 3 { recentlyDisconnected.removeLast(recentlyDisconnected.count - 3) }
            }
        }
        // 重新连上的设备不再算「最近断开」。
        recentlyDisconnected.removeAll { record in current.contains { $0.id == record.id } }

        known = Dictionary(current.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let sorted = current.sorted { a, b in
            if a.hasBattery != b.hasBattery { return a.hasBattery }
            if a.kind.isAudio != b.kind.isAudio { return a.kind.isAudio }
            if a.isExternalUSB != b.isExternalUSB { return !a.isExternalUSB }
            return a.name < b.name
        }
        if sorted != connected { connected = sorted }
        if !ready { ready = true }

        if pending {
            pending = false
            poll()
        }
    }
}
