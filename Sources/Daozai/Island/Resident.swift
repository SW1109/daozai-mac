import AppKit
import SwiftUI

/// 收起时常驻在刘海旁边的小组件。可以同时开好几样，按设置里的顺序排，放不下的从后往前省掉。
/// 对应岛仔 bar_layout.rs / resident_settings.rs 的常驻栏（时间、电量、天气、额度、岛仔、性能、蓝牙）。
/// 放歌、未读、专注、健康提醒这些临时内容出现时排在最前面，常驻组件跟在后面。
enum ResidentItem: String, CaseIterable, Identifiable, Codable {
    case date
    case lunar
    case weather
    case pet
    case quota
    case bluetooth
    case battery
    case network
    case cpu
    case memory

    var id: String { rawValue }

    var title: String {
        switch self {
        case .date: return "日期"
        case .lunar: return "农历"
        case .weather: return "天气"
        case .pet: return "岛仔表情"
        case .quota: return "AI 额度"
        case .bluetooth: return "蓝牙电量"
        case .battery: return "电脑电量"
        case .network: return "实时网速"
        case .cpu: return "CPU"
        case .memory: return "内存"
        }
    }

    var detail: String {
        switch self {
        case .date: return "11月27日 周五"
        case .lunar: return "农历日期，逢节气带上节气"
        case .weather: return "天气图标和当前温度"
        case .pet: return "听歌时跟着唱，久不操作会犯困、睡着"
        case .quota: return "排在最前面的 AI 额度账号（在 AI 额度设置里排序）"
        case .bluetooth: return "最多两台已连接设备的电量"
        case .battery: return "菜单栏右边已经有电池图标时可以不开"
        case .network: return "上传和下载速度"
        case .cpu: return "CPU 占用"
        case .memory: return "内存占用"
        }
    }

    var symbol: String {
        switch self {
        case .date: return "calendar"
        case .lunar: return "moon.stars.fill"
        case .weather: return "cloud.sun.fill"
        case .pet: return "face.smiling.inverse"
        case .quota: return "chart.pie.fill"
        case .bluetooth: return "headphones"
        case .battery: return "battery.75percent"
        case .network: return "arrow.up.arrow.down"
        case .cpu: return "cpu"
        case .memory: return "memorychip"
        }
    }

    /// 点一下打开哪一页。
    var page: IslandPage? {
        switch self {
        case .date, .lunar: return .agenda
        case .weather: return .weather
        case .quota: return .quota
        case .bluetooth: return .devices
        case .network, .cpu, .memory: return .performance
        case .battery: return .today
        case .pet: return nil
        }
    }

    /// 要用到性能采样的组件。
    var needsPerformance: Bool { self == .network || self == .cpu || self == .memory }

    /// 旧版「空闲时常驻」只能选一样，换算成新的列表。
    static func migrate(accessory raw: String?) -> [ResidentItem] {
        switch raw {
        case "date"?: return [.date]
        case "dateLunar"?: return [.date, .lunar]
        case "lunar"?: return [.lunar]
        case "network"?: return [.network]
        case "pinnedQuota"?: return [.quota]
        case "pet"?: return [.pet]
        default: return []
        }
    }
}

/// 常驻组件里显示的文字。尺寸计算和视图都用这里，保证量出来的宽度就是画出来的宽度。
enum ResidentFormat {
    static let spacing: CGFloat = 9

    static func shortDate(_ now: Date) -> String {
        let c = Calendar.current.dateComponents([.month, .day], from: now)
        return "\(c.month ?? 0)月\(c.day ?? 0)日"
    }

    static func weekday(_ now: Date) -> String {
        let names = ["周日", "周一", "周二", "周三", "周四", "周五", "周六"]
        return names[(Calendar.current.component(.weekday, from: now) - 1) % 7]
    }

    static func percent(_ fraction: Double) -> String {
        "\(Int((min(max(fraction, 0), 1) * 100).rounded()))%"
    }

    static func petHeight(band: CGFloat) -> CGFloat { max(16, min(band - 6, 26)) }

    static func level(_ device: BluetoothDevice) -> Int? { device.lowest ?? device.caseLevel }

    /// 量文字宽度（和 SwiftUI 的系统字体一致）。同一段文字只量一次。
    @MainActor private static var cache: [String: CGFloat] = [:]

    @MainActor
    static func width(_ text: String, size: CGFloat, weight: NSFont.Weight, rounded: Bool = false, digits: Bool = false) -> CGFloat {
        let key = "\(text)|\(size)|\(weight.rawValue)|\(rounded)|\(digits)"
        if let cached = cache[key] { return cached }
        var font = digits ? NSFont.monospacedDigitSystemFont(ofSize: size, weight: weight) : NSFont.systemFont(ofSize: size, weight: weight)
        if rounded, let descriptor = font.fontDescriptor.withDesign(.rounded), let roundedFont = NSFont(descriptor: descriptor, size: size) {
            font = roundedFont
        }
        let value = ceil((text as NSString).size(withAttributes: [.font: font]).width) + 1
        if cache.count > 400 { cache.removeAll() }
        cache[key] = value
        return value
    }
}

/// 收起时两侧的排布：临时内容（放歌、未读……）的宽度，加上排得下的常驻组件。
struct WingPlan: Equatable {
    var left: CGFloat
    var right: CGFloat
    var residentLeft: [ResidentItem]
    var residentRight: [ResidentItem]
}

extension IslandModel {
    /// 已连接、报告了电量的蓝牙设备，最多两台。设备设置里选过的优先，没选时按连接列表的顺序。
    var residentBluetoothDevices: [BluetoothDevice] {
        let candidates = bluetooth.connected.filter { ResidentFormat.level($0) != nil }
        let chosen = prefs.residentBluetooth
        if !chosen.isEmpty {
            let picked = chosen.compactMap { id in candidates.first { $0.id == id } }
            if !picked.isEmpty { return Array(picked.prefix(2)) }
        }
        return Array(candidates.prefix(2))
    }

    /// 现在有内容可显示的常驻组件（按设置里的顺序）。
    var residentAvailable: [ResidentItem] {
        guard prefs.showCollapsedWings, !prefs.minimalIsland else { return [] }
        return prefs.residentItems.filter { item in
            switch item {
            case .date, .pet: return true
            case .lunar: return LunarCache.shared.info(for: clock.now) != nil
            case .weather: return weather.snapshot != nil
            case .quota: return quota.pinnedDisplay != nil
            case .bluetooth: return !residentBluetoothDevices.isEmpty
            case .battery: return battery.hasBattery && battery.level != nil
            case .network, .cpu, .memory: return performance.latest != nil
            }
        }
    }

    /// 岛仔在唱歌：选了岛仔表情、开了「听歌时由岛仔来唱」并且正在放歌。这时不再单独显示封面。
    var petIsSinging: Bool {
        prefs.showCollapsedWings && !prefs.minimalIsland && prefs.residentItems.contains(.pet) && prefs.petSingsAlong
            && (nowPlaying.current?.isPlaying ?? false)
    }

    /// 一个常驻组件占多宽（不含两侧留白）。和 CollapsedView 里的画法一一对应。
    func residentWidth(_ item: ResidentItem, band: CGFloat) -> CGFloat {
        let now = clock.now
        switch item {
        case .date:
            return ResidentFormat.width(ResidentFormat.shortDate(now), size: 11, weight: .semibold) + 4
                + ResidentFormat.width(ResidentFormat.weekday(now), size: 10, weight: .medium)
        case .lunar:
            guard let lunar = LunarCache.shared.info(for: now) else { return 0 }
            var width = ResidentFormat.width(lunar.label, size: 11, weight: .medium)
            if let term = lunar.solarTerm { width += 3 + ResidentFormat.width(term, size: 9.5, weight: .semibold) + 8 }
            return width
        case .weather:
            guard let snapshot = weather.snapshot else { return 0 }
            return 16 + 3 + ResidentFormat.width(WeatherPage.degrees(snapshot.temp), size: 11, weight: .semibold, rounded: true)
        case .pet:
            let height = ResidentFormat.petHeight(band: band)
            return (height * 46 / 28).rounded(.up) + (petIsSinging ? 4 + 16 : 0)
        case .quota:
            guard let pinned = quota.pinnedDisplay else { return 0 }
            let alias = min(ResidentFormat.width(pinned.account.alias, size: 10, weight: .semibold), 64)
            return 6 + 4 + alias + 4 + ResidentFormat.width(Self.quotaText(pinned.snapshot), size: 10, weight: .bold, rounded: true)
        case .bluetooth:
            let devices = residentBluetoothDevices
            guard !devices.isEmpty else { return 0 }
            let parts = devices.map { 15 + 2 + ResidentFormat.width("\(ResidentFormat.level($0) ?? 0)%", size: 10.5, weight: .semibold, rounded: true) }
            return parts.reduce(0, +) + CGFloat(parts.count - 1) * 7
        case .battery:
            return 22 + 2 + ResidentFormat.width("\(battery.level ?? 0)%", size: 10.5, weight: .semibold, rounded: true)
        case .network:
            // 网速每秒都在变，用固定宽度，免得岛体跟着抖。
            return 8 + 2 + ResidentFormat.width("88.8M", size: 9, weight: .semibold, rounded: true)
        case .cpu:
            return ResidentFormat.width("CPU", size: 8.5, weight: .bold) + 3 + ResidentFormat.width("100%", size: 10.5, weight: .semibold, rounded: true)
        case .memory:
            return ResidentFormat.width("内存", size: 8.5, weight: .bold) + 3 + ResidentFormat.width("100%", size: 10.5, weight: .semibold, rounded: true)
        }
    }

    static func quotaText(_ snapshot: QuotaSnapshot) -> String {
        snapshot.rings.first?.valueText ?? snapshot.balances.first?.text ?? "—"
    }

    /// 排布：`primary` 是临时内容占的宽度（含留白；没有时为 0），`budget` 是这一侧最多还能用多宽。
    func wingPlan(band: CGFloat, primary: (left: CGFloat, right: CGFloat), leftBudget: CGFloat, rightBudget: CGFloat) -> WingPlan {
        let items = residentAvailable
        let leftOnly = prefs.wingDirection == .leftOnly
        var plan = WingPlan(left: primary.left, right: primary.right, residentLeft: [], residentRight: [])
        guard !items.isEmpty else { return plan }

        // 对称时前一半放左边、后一半放右边；仅向左时都放左边。
        let splitAt = leftOnly ? items.count : (items.count + 1) / 2
        func fill(_ list: ArraySlice<ResidentItem>, base: CGFloat, emptyPadding: CGFloat, budget: CGFloat) -> (CGFloat, [ResidentItem]) {
            var width = base
            var placed: [ResidentItem] = []
            for item in list {
                let w = residentWidth(item, band: band)
                guard w > 0 else { continue }
                let next = width + (width == 0 ? emptyPadding : ResidentFormat.spacing) + w
                if next > budget { break }
                width = next
                placed.append(item)
            }
            return (width, placed)
        }
        let left = fill(items[..<splitAt], base: primary.left, emptyPadding: 14, budget: leftBudget)
        plan.left = left.0
        plan.residentLeft = left.1
        if !leftOnly {
            let right = fill(items[splitAt...], base: primary.right, emptyPadding: 14, budget: rightBudget)
            plan.right = right.0
            plan.residentRight = right.1
        }
        return plan
    }

    /// 常驻组件的「指纹」：内容或宽度变了才需要重新排布岛体。
    var residentSignature: String {
        let band = geometry.notchSize.height
        return residentAvailable.map { "\($0.rawValue):\(Int(residentWidth($0, band: band)))" }.joined(separator: ",")
    }
}
