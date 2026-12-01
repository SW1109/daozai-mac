import SwiftUI

/// 展开后的「设备」页：已连接的蓝牙、2.4G 接收器与有线外设，以及最近断开的蓝牙设备。
struct DevicesPage: View {
    @ObservedObject var bluetooth: BluetoothService
    /// 不直接订阅每秒心跳：仅在「最近断开」列表处按 30 秒局部刷新相对时间。
    let clock: ClockService
    @ObservedObject var prefs: Preferences

    var body: some View {
        Group {
            if bluetooth.connected.isEmpty && bluetooth.recentlyDisconnected.isEmpty {
                VStack(spacing: 6) {
                    Image(systemName: "headphones")
                        .font(.system(size: 20, weight: .semibold))
                        .foregroundStyle(Color.ink.opacity(0.5))
                    Text(bluetooth.ready ? "没有已连接的外设" : "正在读取外设…")
                        .font(.system(size: 13, weight: .semibold))
                    Text("支持蓝牙设备、2.4G 无线接收器与外接有线鼠标键盘")
                        .font(.system(size: 11))
                        .foregroundStyle(Color.ink.opacity(0.5))
                }
            } else {
                ScrollView(.vertical, showsIndicators: false) {
                    VStack(spacing: 6) {
                        ForEach(bluetooth.connected) { device in
                            DeviceRow(device: device, threshold: prefs.bluetoothLowBattery)
                        }
                        if !bluetooth.recentlyDisconnected.isEmpty {
                            Text("最近断开")
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(Color.ink.opacity(0.4))
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.top, 2)
                            TimelineView(.periodic(from: .now, by: 30)) { context in
                                VStack(spacing: 4) {
                                    ForEach(bluetooth.recentlyDisconnected) { record in
                                        HStack(spacing: 8) {
                                            Image(systemName: record.kind.symbol)
                                                .font(.system(size: 12))
                                                .frame(width: 20)
                                            Text(record.name)
                                                .font(.system(size: 11, weight: .medium))
                                                .lineLimit(1)
                                            Spacer(minLength: 0)
                                            Text(CodeRow.relative(record.at, now: context.date))
                                                .font(.system(size: 10))
                                                .monospacedDigit()
                                        }
                                        .foregroundStyle(Color.ink.opacity(0.45))
                                        .padding(.horizontal, 10)
                                    }
                                }
                            }
                        }
                    }
                    .padding(.vertical, 4)
                }
            }
        }
        .onAppear { bluetooth.poll() }
    }
}

struct DeviceRow: View {
    let device: BluetoothDevice
    let threshold: Int

    private var emptyStatusText: String {
        switch device.connection {
        case .wired: return "已连接 · 有线供电"
        case .receiver: return "已连接 · 等待外设唤醒或上报电量"
        case .bluetooth: return "已连接 · 系统未收到电量广播"
        }
    }

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: device.kind.symbol)
                .font(.system(size: 16, weight: .medium))
                .frame(width: 24)
            VStack(alignment: .leading, spacing: 3) {
                Text(device.name)
                    .font(.system(size: 12, weight: .semibold))
                    .lineLimit(1)
                if let label = device.connectionLabel {
                    Text(label)
                        .font(.system(size: 10))
                        .foregroundStyle(Color.ink.opacity(0.45))
                        .lineLimit(1)
                }
                if device.hasBattery {
                    HStack(spacing: 10) {
                        if let single = device.single { BatteryMeter(label: nil, level: single, threshold: threshold) }
                        if let left = device.left { BatteryMeter(label: "左", level: left, threshold: threshold) }
                        if let right = device.right { BatteryMeter(label: "右", level: right, threshold: threshold) }
                        if let caseLevel = device.caseLevel { BatteryMeter(label: "盒", level: caseLevel, threshold: 0) }
                        if device.charging {
                            HStack(spacing: 2) {
                                Image(systemName: "bolt.fill")
                                    .font(.system(size: 8.5, weight: .bold))
                                Text("充电中")
                                    .font(.system(size: 9.5, weight: .semibold))
                            }
                            .foregroundStyle(.green)
                        }
                    }
                } else {
                    Text(emptyStatusText)
                        .font(.system(size: 10))
                        .foregroundStyle(Color.ink.opacity(0.45))
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(RoundedRectangle(cornerRadius: 9).fill(Color.ink.opacity(0.07)))
    }
}

struct BatteryMeter: View {
    let label: String?
    let level: Int
    let threshold: Int

    private var color: Color {
        if level <= 10 { return .red }
        if threshold > 0 && level <= threshold { return .orange }
        return .green
    }

    var body: some View {
        HStack(spacing: 4) {
            if let label {
                Text(label)
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(Color.ink.opacity(0.5))
            }
            ZStack(alignment: .leading) {
                Capsule().fill(Color.ink.opacity(0.15))
                Capsule().fill(color)
                    .frame(width: max(3, 34 * CGFloat(level) / 100))
            }
            .frame(width: 34, height: 5)
            Text("\(level)%")
                .font(.system(size: 10, weight: .semibold))
                .monospacedDigit()
        }
    }
}
