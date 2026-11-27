import AppKit
import Foundation
import ServiceManagement
import Combine

enum DisplayMode: String, CaseIterable, Identifiable {
    /// 优先放在带刘海的内建屏；没有刘海屏时放在主显示器。
    case notchFirst
    /// 始终放在主显示器（带菜单栏的那块屏幕）。
    case primary
    /// 固定放在用户指定的显示器（断开时自动回退到主显示器）。
    case specific

    var id: String { rawValue }

    var title: String {
        switch self {
        case .notchFirst: return "刘海屏优先"
        case .primary: return "主显示器（带菜单栏）"
        case .specific: return "指定显示器"
        }
    }
}

/// 岛体外观皮肤。先只做两款：深色（和刘海融为一体）与毛玻璃（透出身后的桌面）。
/// 岛体外观皮肤，和岛仔的五款一一对应（rawValue 沿用旧版，已保存的设置不受影响）。
enum IslandSkin: String, CaseIterable, Identifiable {
    case classicBlack
    case cream
    case glassLight
    case darkGlass
    case fluid

    var id: String { rawValue }

    var title: String {
        switch self {
        case .classicBlack: return "经典"
        case .cream: return "奶油"
        case .glassLight: return "毛玻璃·浅"
        case .darkGlass: return "毛玻璃·深"
        case .fluid: return "悬浮云"
        }
    }

    var detail: String {
        switch self {
        case .classicBlack: return "纯黑岛体，和刘海融为一体"
        case .cream: return "暖白底色配深棕文字，柔和明亮"
        case .glassLight: return "浅色磨砂玻璃，透出桌面颜色，文字为深色"
        case .darkGlass: return "刘海一带保持纯黑，下方透出桌面"
        case .fluid: return "半透明灰底随封面换色，光晕跟随鼠标。作者：啵（@hanhb123）"
        }
    }

    /// 浅色底：有刘海的屏幕上，刘海本身仍是黑色的，会显示成岛中间的一块黑。
    var isLight: Bool { self == .cream || self == .glassLight }

    /// 旧版本保存过的其他皮肤一律归到毛玻璃。
    static func migrate(_ raw: String?) -> IslandSkin {
        guard let raw else { return .darkGlass }
        return IslandSkin(rawValue: raw) ?? .darkGlass
    }
}

/// 岛体轮廓：刘海（顶部两侧向外翻，像屏幕刘海融进顶边）或胶囊（四角圆润）。对应岛仔 IslandShape。
enum IslandOutline: String, CaseIterable, Identifiable {
    case notch
    case pill

    var id: String { rawValue }

    var title: String {
        switch self {
        case .notch: return "刘海"
        case .pill: return "胶囊"
        }
    }
}

/// 展开面板及无刘海胶囊尺寸档位（有刘海屏幕会严格保护物理刘海贴合尺寸不变形）。
enum IslandScale: String, CaseIterable, Identifiable {
    case compact
    case standard
    case spacious

    var id: String { rawValue }

    var title: String {
        switch self {
        case .compact: return "紧凑"
        case .standard: return "标准"
        case .spacious: return "舒展"
        }
    }

    var factor: CGFloat {
        switch self {
        case .compact: return 0.92
        case .standard: return 1.0
        case .spacious: return 1.1
        }
    }
}

/// 收起状态刘海两侧翅膀的延展方向。
enum WingDirection: String, CaseIterable, Identifiable {
    case leftOnly
    case symmetric

    var id: String { rawValue }

    var title: String {
        switch self {
        case .leftOnly: return "仅向左侧延展（不挡右侧图标）"
        case .symmetric: return "向两侧对称延展"
        }
    }
}

/// 收起态单行歌词显示位置。
enum CollapsedLyricsPlacement: String, CaseIterable, Identifiable {
    case menuBarLeft
    case belowNotch
    case hidden

    var id: String { rawValue }

    var title: String {
        switch self {
        case .menuBarLeft: return "菜单栏内·左侧（不挡下方应用）"
        case .belowNotch: return "刘海下方（悬垂）"
        case .hidden: return "收起时不显示"
        }
    }
}

/// 无刘海屏幕（外接屏等）小岛顶部水平停靠位置。
enum PillHorizontalPosition: String, CaseIterable, Identifiable {
    case center
    case left

    var id: String { rawValue }

    var title: String {
        switch self {
        case .center: return "顶部居中"
        case .left: return "顶部偏左（避让右侧图标）"
        }
    }
}

/// 设置窗口自己的外观，不影响小岛（小岛永远是深色）。
enum SettingsAppearance: String, CaseIterable, Identifiable {
    case system, light, dark

    var id: String { rawValue }

    var title: String {
        switch self {
        case .system: return "跟随系统"
        case .light: return "浅色"
        case .dark: return "深色"
        }
    }

    var appearance: NSAppearance? {
        switch self {
        case .system: return nil
        case .light: return NSAppearance(named: .aqua)
        case .dark: return NSAppearance(named: .darkAqua)
        }
    }
}

/// 用户设置，写入 UserDefaults。
@MainActor
final class Preferences: ObservableObject {
    private let defaults: UserDefaults

    @Published var displayMode: DisplayMode {
        didSet { defaults.set(displayMode.rawValue, forKey: Keys.displayMode) }
    }
    /// 指定显示器的 CGDirectDisplayID（0 表示尚未选择）。
    @Published var preferredScreenID: UInt32 {
        didSet { defaults.set(Int(preferredScreenID), forKey: Keys.preferredScreenID) }
    }
    /// 指定显示器的名称（显示器重连 ID 变化时用于回退匹配）。
    @Published var preferredScreenName: String {
        didSet { defaults.set(preferredScreenName, forKey: Keys.preferredScreenName) }
    }
    @Published var settingsAppearance: SettingsAppearance {
        didSet { defaults.set(settingsAppearance.rawValue, forKey: Keys.settingsAppearance) }
    }
    @Published var skin: IslandSkin {
        didSet {
            defaults.set(skin.rawValue, forKey: Keys.skin)
            IslandPalette.apply(skin)
        }
    }
    @Published var islandOutline: IslandOutline {
        didSet { defaults.set(islandOutline.rawValue, forKey: Keys.islandOutline) }
    }
    @Published var islandScale: IslandScale {
        didSet { defaults.set(islandScale.rawValue, forKey: Keys.islandScale) }
    }
    @Published var wingDirection: WingDirection {
        didSet { defaults.set(wingDirection.rawValue, forKey: Keys.wingDirection) }
    }
    @Published var pillHorizontalPosition: PillHorizontalPosition {
        didSet { defaults.set(pillHorizontalPosition.rawValue, forKey: Keys.pillHorizontalPosition) }
    }
    @Published var albumAmbientGlow: Bool {
        didSet { defaults.set(albumAmbientGlow, forKey: Keys.albumAmbientGlow) }
    }
    /// 收起时总开关：关闭后彻底收起刘海两侧翅膀。
    @Published var showCollapsedWings: Bool {
        didSet { defaults.set(showCollapsedWings, forKey: Keys.showCollapsedWings) }
    }
    @Published var showMusicWings: Bool {
        didSet { defaults.set(showMusicWings, forKey: Keys.showMusicWings) }
    }
    @Published var showUnreadWings: Bool {
        didSet { defaults.set(showUnreadWings, forKey: Keys.showUnreadWings) }
    }
    /// 收起时常驻在刘海旁边的组件（按顺序；不在列表里的不显示）。
    @Published var residentItems: [ResidentItem] {
        didSet { defaults.set(residentItems.map { $0.rawValue }, forKey: Keys.residentItems) }
    }
    /// 常驻显示哪几台蓝牙设备（设备 ID，最多两台）；为空时自动选已连接、有电量的前两台。
    @Published var residentBluetooth: [String] {
        didSet { defaults.set(residentBluetooth, forKey: Keys.residentBluetooth) }
    }
    @Published var peekOnTrackChange: Bool {
        didSet { defaults.set(peekOnTrackChange, forKey: Keys.peekOnTrackChange) }
    }
    @Published var peekOnPowerChange: Bool {
        didSet { defaults.set(peekOnPowerChange, forKey: Keys.peekOnPowerChange) }
    }
    @Published var peekOnVolumeChange: Bool {
        didSet { defaults.set(peekOnVolumeChange, forKey: Keys.peekOnVolumeChange) }
    }
    @Published var peekOnCapsLock: Bool {
        didSet { defaults.set(peekOnCapsLock, forKey: Keys.peekOnCapsLock) }
    }
    @Published var peekOnInputSourceChange: Bool {
        didSet { defaults.set(peekOnInputSourceChange, forKey: Keys.peekOnInputSourceChange) }
    }
    /// 新邮件在刘海处提示。
    @Published var peekOnNewMail: Bool {
        didSet { defaults.set(peekOnNewMail, forKey: Keys.peekOnNewMail) }
    }
    /// 只提示带验证码的邮件（验证码本来就会单独弹出，所以打开后普通邮件不再弹）。
    @Published var mailCodeOnly: Bool {
        didSet { defaults.set(mailCodeOnly, forKey: Keys.mailCodeOnly) }
    }
    /// 音乐页显示音量调节。
    @Published var musicVolumeControl: Bool {
        didSet { defaults.set(musicVolumeControl, forKey: Keys.musicVolumeControl) }
    }
    /// 选了「岛仔表情」时，听歌也由岛仔来唱（不显示封面）。
    @Published var petSingsAlong: Bool {
        didSet { defaults.set(petSingsAlong, forKey: Keys.petSingsAlong) }
    }
    /// 时间用 12 小时制。
    @Published var clock12h: Bool {
        didSet {
            defaults.set(clock12h, forKey: Keys.clock12h)
            syncClock()
        }
    }
    /// 时间前面加时段：0 不加；1 上午 / 下午；2 凌晨、上午、中午、下午、傍晚、晚上。
    @Published var clockPeriod: Int {
        didSet {
            defaults.set(clockPeriod, forKey: Keys.clockPeriod)
            syncClock()
        }
    }
    /// 时间显示到秒。
    @Published var clockSeconds: Bool {
        didSet {
            defaults.set(clockSeconds, forKey: Keys.clockSeconds)
            syncClock()
        }
    }
    /// 极简模式：收起时贴合刘海，不显示常驻组件、封面和单行歌词。
    @Published var minimalIsland: Bool {
        didSet { defaults.set(minimalIsland, forKey: Keys.minimalIsland) }
    }
    /// 把标为已读 / 未读、移到回收站、恢复同步到邮箱服务器（默认只在本机整理）。
    @Published var mailSyncOperations: Bool {
        didSet { defaults.set(mailSyncOperations, forKey: Keys.mailSyncOperations) }
    }
    /// 邮件验证码多久后自动遮住（秒，0 = 不遮）。
    @Published var mailCodeHide: Int {
        didSet { defaults.set(mailCodeHide, forKey: Keys.mailCodeHide) }
    }
    /// 外接屏上的胶囊收起静止时缓慢左右移动几个像素，减轻 OLED 屏的残影。
    @Published var oledShift: Bool {
        didSet { defaults.set(oledShift, forKey: Keys.oledShift) }
    }
    @Published var peekOnNetworkChange: Bool {
        didSet { defaults.set(peekOnNetworkChange, forKey: Keys.peekOnNetworkChange) }
    }
    /// 笔记本电池电量低于多少时提醒（0 = 不提醒）。
    @Published var batteryLowThreshold: Int {
        didSet { defaults.set(batteryLowThreshold, forKey: Keys.batteryLowThreshold) }
    }
    /// 悬停多久后展开（秒）。岛仔默认 HOVER_INTENT = 0.20。
    @Published var hoverDelay: Double {
        didSet { defaults.set(hoverDelay, forKey: Keys.hoverDelay) }
    }
    /// 移开多久后收起（秒）。
    @Published var leaveDelay: Double {
        didSet { defaults.set(leaveDelay, forKey: Keys.leaveDelay) }
    }
    @Published var hideFromCapture: Bool {
        didSet { defaults.set(hideFromCapture, forKey: Keys.hideFromCapture) }
    }
    @Published var collapsedLyricsPlacement: CollapsedLyricsPlacement {
        didSet { defaults.set(collapsedLyricsPlacement.rawValue, forKey: Keys.collapsedLyricsPlacement) }
    }
    /// 展开页排序（IslandPage.rawValue 列表）。
    @Published var pageOrder: [String] {
        didSet { defaults.set(pageOrder, forKey: Keys.pageOrder) }
    }
    /// 隐藏的展开页（IslandPage.rawValue 列表）。
    @Published var disabledPages: [String] {
        didSet { defaults.set(disabledPages, forKey: Keys.disabledPages) }
    }
    /// 读取 Dock 红点显示未读消息（需要辅助功能权限）。
    @Published var unreadEnabled: Bool {
        didSet { defaults.set(unreadEnabled, forKey: Keys.unreadEnabled) }
    }
    /// 勾选的消息客户端（MessengerApp.rawValue）。
    @Published var unreadApps: [String] {
        didSet { defaults.set(unreadApps, forKey: Keys.unreadApps) }
    }
    /// 其他应用（邮件、Telegram、Slack……）的 Dock 红点也显示。
    @Published var unreadOtherApps: Bool {
        didSet { defaults.set(unreadOtherApps, forKey: Keys.unreadOtherApps) }
    }
    /// 来新消息时在刘海处弹出提示。
    @Published var peekOnUnread: Bool {
        didSet { defaults.set(peekOnUnread, forKey: Keys.peekOnUnread) }
    }
    /// 蓝牙设备连上时提示（带电量）。
    @Published var peekOnBluetoothConnect: Bool {
        didSet { defaults.set(peekOnBluetoothConnect, forKey: Keys.peekOnBluetoothConnect) }
    }
    /// 蓝牙设备断开时提示。
    @Published var peekOnBluetoothDisconnect: Bool {
        didSet { defaults.set(peekOnBluetoothDisconnect, forKey: Keys.peekOnBluetoothDisconnect) }
    }
    /// 蓝牙设备电量低于多少时提醒（0 = 不提醒）。
    @Published var bluetoothLowBattery: Int {
        didSet { defaults.set(bluetoothLowBattery, forKey: Keys.bluetoothLowBattery) }
    }
    /// 前台应用全屏时隐藏小岛（验证码和日程提醒照常弹出）。
    @Published var hideInFullscreen: Bool {
        didSet { defaults.set(hideInFullscreen, forKey: Keys.hideInFullscreen) }
    }
    /// 日程开始前在小岛上提醒。
    @Published var calendarReminders: Bool {
        didSet { defaults.set(calendarReminders, forKey: Keys.calendarReminders) }
    }
    /// 提前几分钟提醒。
    @Published var reminderLeadMinutes: Int {
        didSet { defaults.set(reminderLeadMinutes, forKey: Keys.reminderLeadMinutes) }
    }
    /// 收到验证码时自动复制到剪贴板。
    @Published var autoCopyCodes: Bool {
        didSet { defaults.set(autoCopyCodes, forKey: Keys.autoCopyCodes) }
    }
    /// 读取「信息」里的短信验证码（需要完全磁盘访问权限）。
    @Published var readMessages: Bool {
        didSet { defaults.set(readMessages, forKey: Keys.readMessages) }
    }

    private enum Keys {
        static let displayMode = "displayMode"
        static let preferredScreenID = "preferredScreenID"
        static let preferredScreenName = "preferredScreenName"
        static let settingsAppearance = "settingsAppearance"
        static let skin = "skin"
        static let islandScale = "islandScale"
        static let islandOutline = "islandOutline"
        static let wingDirection = "wingDirection"
        static let pillHorizontalPosition = "pillHorizontalPosition"
        static let albumAmbientGlow = "albumAmbientGlow"
        static let showCollapsedWings = "showCollapsedWings"
        static let showMusicWings = "showMusicWings"
        static let showUnreadWings = "showUnreadWings"
        static let collapsedAccessory = "collapsedAccessory"
        static let residentItems = "residentItems"
        static let residentBluetooth = "residentBluetooth"
        static let peekOnTrackChange = "peekOnTrackChange"
        static let peekOnPowerChange = "peekOnPowerChange"
        static let peekOnVolumeChange = "peekOnVolumeChange"
        static let peekOnCapsLock = "peekOnCapsLock"
        static let peekOnInputSourceChange = "peekOnInputSourceChange"
        static let peekOnNetworkChange = "peekOnNetworkChange"
        static let peekOnNewMail = "peekOnNewMail"
        static let mailCodeOnly = "mailCodeOnly"
        static let musicVolumeControl = "musicVolumeControl"
        static let petSingsAlong = "petSingsAlong"
        static let clock12h = "clock12h"
        static let clockPeriod = "clockPeriod"
        static let clockSeconds = "clockSeconds"
        static let minimalIsland = "minimalIsland"
        static let mailSyncOperations = "mailSyncOperations"
        static let mailCodeHide = "mailCodeHide"
        static let oledShift = "oledShift"
        static let batteryLowThreshold = "batteryLowThreshold"
        static let hoverDelay = "hoverDelay"
        static let leaveDelay = "leaveDelay"
        static let hideFromCapture = "hideFromCapture"
        static let showCollapsedLyrics = "showCollapsedLyrics"
        static let collapsedLyricsPlacement = "collapsedLyricsPlacement"
        static let pageOrder = "pageOrder"
        static let disabledPages = "disabledPages"
        static let calendarReminders = "calendarReminders"
        static let hideInFullscreen = "hideInFullscreen"
        static let peekOnBluetoothConnect = "peekOnBluetoothConnect"
        static let peekOnBluetoothDisconnect = "peekOnBluetoothDisconnect"
        static let bluetoothLowBattery = "bluetoothLowBattery"
        static let unreadEnabled = "unreadEnabled"
        static let unreadApps = "unreadApps"
        static let unreadOtherApps = "unreadOtherApps"
        static let peekOnUnread = "peekOnUnread"
        static let reminderLeadMinutes = "reminderLeadMinutes"
        static let autoCopyCodes = "autoCopyCodes"
        static let readMessages = "readMessages"
    }

    private func syncClock() {
        ClockOptions.current = ClockOptions(twelveHour: clock12h, period: clockPeriod, seconds: clockSeconds)
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        displayMode = DisplayMode(rawValue: defaults.string(forKey: Keys.displayMode) ?? "") ?? .notchFirst
        preferredScreenID = UInt32(max(0, defaults.integer(forKey: Keys.preferredScreenID)))
        preferredScreenName = defaults.string(forKey: Keys.preferredScreenName) ?? ""
        settingsAppearance = SettingsAppearance(rawValue: defaults.string(forKey: Keys.settingsAppearance) ?? "") ?? .system
        skin = IslandSkin.migrate(defaults.string(forKey: Keys.skin))
        islandScale = IslandScale(rawValue: defaults.string(forKey: Keys.islandScale) ?? "") ?? .standard
        islandOutline = IslandOutline(rawValue: defaults.string(forKey: Keys.islandOutline) ?? "") ?? .notch
        wingDirection = WingDirection(rawValue: defaults.string(forKey: Keys.wingDirection) ?? "") ?? .leftOnly
        pillHorizontalPosition = PillHorizontalPosition(rawValue: defaults.string(forKey: Keys.pillHorizontalPosition) ?? "") ?? .center
        albumAmbientGlow = defaults.object(forKey: Keys.albumAmbientGlow) as? Bool ?? true
        showCollapsedWings = defaults.object(forKey: Keys.showCollapsedWings) as? Bool ?? true
        showMusicWings = defaults.object(forKey: Keys.showMusicWings) as? Bool ?? true
        showUnreadWings = defaults.object(forKey: Keys.showUnreadWings) as? Bool ?? true
        if let saved = defaults.stringArray(forKey: Keys.residentItems) {
            var seen = Set<ResidentItem>()
            residentItems = saved.compactMap(ResidentItem.init(rawValue:)).filter { seen.insert($0).inserted }
        } else {
            // 旧版只能选一样：换算过来，之后就用新的列表。
            residentItems = ResidentItem.migrate(accessory: defaults.string(forKey: Keys.collapsedAccessory))
        }
        residentBluetooth = defaults.stringArray(forKey: Keys.residentBluetooth) ?? []
        peekOnTrackChange = defaults.object(forKey: Keys.peekOnTrackChange) as? Bool ?? true
        peekOnPowerChange = defaults.object(forKey: Keys.peekOnPowerChange) as? Bool ?? true
        peekOnVolumeChange = defaults.object(forKey: Keys.peekOnVolumeChange) as? Bool ?? true
        peekOnCapsLock = defaults.object(forKey: Keys.peekOnCapsLock) as? Bool ?? true
        peekOnInputSourceChange = defaults.object(forKey: Keys.peekOnInputSourceChange) as? Bool ?? true
        peekOnNetworkChange = defaults.object(forKey: Keys.peekOnNetworkChange) as? Bool ?? true
        peekOnNewMail = defaults.object(forKey: Keys.peekOnNewMail) as? Bool ?? true
        mailCodeOnly = defaults.object(forKey: Keys.mailCodeOnly) as? Bool ?? false
        musicVolumeControl = defaults.object(forKey: Keys.musicVolumeControl) as? Bool ?? true
        petSingsAlong = defaults.object(forKey: Keys.petSingsAlong) as? Bool ?? true
        clock12h = defaults.object(forKey: Keys.clock12h) as? Bool ?? false
        clockPeriod = defaults.object(forKey: Keys.clockPeriod) as? Int ?? 0
        clockSeconds = defaults.object(forKey: Keys.clockSeconds) as? Bool ?? false
        minimalIsland = defaults.object(forKey: Keys.minimalIsland) as? Bool ?? false
        mailSyncOperations = defaults.object(forKey: Keys.mailSyncOperations) as? Bool ?? false
        mailCodeHide = defaults.object(forKey: Keys.mailCodeHide) as? Int ?? 0
        oledShift = defaults.object(forKey: Keys.oledShift) as? Bool ?? false
        batteryLowThreshold = defaults.object(forKey: Keys.batteryLowThreshold) as? Int ?? 20
        hoverDelay = defaults.object(forKey: Keys.hoverDelay) as? Double ?? 0.2
        leaveDelay = defaults.object(forKey: Keys.leaveDelay) as? Double ?? Layout.leaveDelay
        hideFromCapture = defaults.object(forKey: Keys.hideFromCapture) as? Bool ?? false
        if let savedPlacement = defaults.string(forKey: Keys.collapsedLyricsPlacement).flatMap(CollapsedLyricsPlacement.init(rawValue:)) {
            collapsedLyricsPlacement = savedPlacement
        } else if defaults.object(forKey: Keys.showCollapsedLyrics) as? Bool == false {
            collapsedLyricsPlacement = .hidden
        } else {
            collapsedLyricsPlacement = .menuBarLeft
        }
        pageOrder = Self.normalizedOrder(defaults.stringArray(forKey: Keys.pageOrder) ?? [])
        disabledPages = defaults.stringArray(forKey: Keys.disabledPages) ?? []
        calendarReminders = defaults.object(forKey: Keys.calendarReminders) as? Bool ?? true
        hideInFullscreen = defaults.object(forKey: Keys.hideInFullscreen) as? Bool ?? true
        peekOnBluetoothConnect = defaults.object(forKey: Keys.peekOnBluetoothConnect) as? Bool ?? true
        peekOnBluetoothDisconnect = defaults.object(forKey: Keys.peekOnBluetoothDisconnect) as? Bool ?? true
        bluetoothLowBattery = defaults.object(forKey: Keys.bluetoothLowBattery) as? Int ?? 20
        unreadEnabled = defaults.object(forKey: Keys.unreadEnabled) as? Bool ?? true
        unreadApps = defaults.stringArray(forKey: Keys.unreadApps) ?? MessengerApp.allCases.map { $0.rawValue }
        unreadOtherApps = defaults.object(forKey: Keys.unreadOtherApps) as? Bool ?? false
        peekOnUnread = defaults.object(forKey: Keys.peekOnUnread) as? Bool ?? true
        reminderLeadMinutes = defaults.object(forKey: Keys.reminderLeadMinutes) as? Int ?? 5
        autoCopyCodes = defaults.object(forKey: Keys.autoCopyCodes) as? Bool ?? false
        readMessages = defaults.object(forKey: Keys.readMessages) as? Bool ?? false
        syncClock()
        IslandPalette.apply(skin)
    }

    // MARK: - 展开页面排序与显隐

    static func normalizedOrder(_ raw: [String]) -> [String] {
        let valid = Set(IslandPage.allCases.map(\.rawValue))
        var seen = Set<String>()
        var result: [String] = []
        for item in raw where valid.contains(item) && seen.insert(item).inserted {
            result.append(item)
        }
        for page in IslandPage.allCases where seen.insert(page.rawValue).inserted {
            result.append(page.rawValue)
        }
        return result
    }

    var orderedPages: [IslandPage] {
        Self.normalizedOrder(pageOrder).compactMap(IslandPage.init(rawValue:))
    }

    var enabledPages: [IslandPage] {
        let disabled = Set(disabledPages)
        let active = orderedPages.filter { !disabled.contains($0.rawValue) }
        return active.isEmpty ? [.today] : active
    }

    func isPageEnabled(_ page: IslandPage) -> Bool {
        enabledPages.contains(page)
    }

    func setPage(_ page: IslandPage, enabled: Bool) {
        var next = Set(disabledPages)
        if enabled {
            next.remove(page.rawValue)
        } else {
            // 至少保留一个启用页面，避免展开后空白。
            let remaining = orderedPages.filter { $0 != page && !next.contains($0.rawValue) }
            guard !remaining.isEmpty else { return }
            next.insert(page.rawValue)
        }
        disabledPages = orderedPages.map(\.rawValue).filter { next.contains($0) }
    }

    func movePage(_ page: IslandPage, offset: Int) {
        var list = orderedPages.map(\.rawValue)
        guard let index = list.firstIndex(of: page.rawValue) else { return }
        let target = index + offset
        guard list.indices.contains(target) else { return }
        list.swapAt(index, target)
        pageOrder = list
    }

    func resetPages() {
        pageOrder = IslandPage.allCases.map(\.rawValue)
        disabledPages = []
    }
}

/// 登录时启动。只有打包成 .app（最好放在「应用程序」里）后才能注册成功。
enum LaunchAtLogin {
    static var isEnabled: Bool { SMAppService.mainApp.status == .enabled }

    static func set(_ enabled: Bool) throws {
        if enabled {
            try SMAppService.mainApp.register()
        } else {
            try SMAppService.mainApp.unregister()
        }
    }
}

/// 设置窗口里「登录时启动」的状态。
/// 用 ObservableObject 而不是 @State：新版 SDK 里 @State 是宏，只有完整版 Xcode 带宏插件，
/// 仅装 Command Line Tools 时无法编译。
@MainActor
final class LoginItemState: ObservableObject {
    @Published private(set) var isEnabled = LaunchAtLogin.isEnabled
    @Published private(set) var error: String?

    func set(_ enabled: Bool) {
        do {
            try LaunchAtLogin.set(enabled)
            error = nil
        } catch let failure {
            error = "需要先用 make bundle 打包成 .app 并放进「应用程序」：\(failure.localizedDescription)"
        }
        isEnabled = LaunchAtLogin.isEnabled
    }
}
