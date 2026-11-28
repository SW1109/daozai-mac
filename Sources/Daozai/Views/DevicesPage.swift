import SwiftUI

/// 展开后的「设备」页：已连接的蓝牙设备与电量，以及最近断开的设备。
struct DevicesPage: View {
    @ObservedObject var bluetooth: BluetoothService
    @ObservedObject var clock: ClockService
    @ObservedObject var prefs: Preferences

    var body: some View {
        if bluetooth.connected.isEmpty && bluetooth.recentlyDisconnected.isEmpty {
            VStack(spacing: 6) {
                Image(systemName: "headphones")
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(Color.ink.opacity(0.5))
                Text(bluetooth.ready ? "没有已连接的无线设备" : "正在读取无线设备…")
                    .font(.system(size: 13, weight: .semibold))
                Text("耳机、键盘、鼠标连上后会显示电量")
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
                        ForEach(bluetooth.recentlyDisconnected) { record in
                            HStack(spacing: 8) {
                                Image(systemName: record.kind.symbol)
                                    .font(.system(size: 12))
                                    .frame(width: 20)
                                Text(record.name)
                                    .font(.system(size: 11, weight: .medium))
                                    .lineLimit(1)
                                Spacer(minLength: 0)
                                Text(CodeRow.relative(record.at, now: clock.now))
                                    .font(.system(size: 10))
                                    .monospacedDigit()
                            }
                            .foregroundStyle(Color.ink.opacity(0.45))
                            .padding(.horizontal, 10)
                        }
                    }
                }
                .padding(.vertical, 4)
            }
        }
    }
}

struct DeviceRow: View {
    let device: BluetoothDevice
    let threshold: Int

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: device.kind.symbol)
                .font(.system(size: 16, weight: .medium))
                .frame(width: 24)
            VStack(alignment: .leading, spacing: 3) {
                Text(device.name)
                    .font(.system(size: 12, weight: .semibold))
                    .lineLimit(1)
                if let receiver = device.receiver {
                    Text(receiver + " · USB 接收器")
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
                    }
                } else {
                    Text("已连接 · 设备没有报告电量")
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
