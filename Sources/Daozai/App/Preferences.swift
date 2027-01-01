import AppKit
import Foundation
import ServiceManagement
import Combine

enum DisplayMode: String, CaseIterable, Identifiable {
    /// 优先放在带刘海的内建屏；没有刘海屏时放在主显示器。
    case notchFirst
    /// 始终放在主显示器（带菜单栏的那块屏幕）。
    case primary
    /// 自动跟随鼠标指针所在的显示器。
    case followMouse
    /// 固定放在用户指定的显示器（断开时自动回退到主显示器）。
    case specific

    var id: String { rawValue }

    var title: String {
        switch self {
        case .notchFirst: return "刘海 / 药丸屏优先"
        case .primary: return "主显示器（带菜单栏）"
        case .followMouse: return "跟随鼠标所在屏幕"
        case .specific: return "指定显示器"
        }
    }
}

/// 按住指定修饰键时临时开启鼠标穿透，方便直接操作被小岛遮挡的窗口或标签页。
enum PassthroughModifier: String, CaseIterable, Identifiable {
    case off
    case option
    case command
    case control
    case shift

    var id: String { rawValue }

    var title: String {
        switch self {
        case .off: return "关闭"
        case .option: return "⌥ Option"
        case .command: return "⌘ Command"
        case .control: return "⌃ Control"
        case .shift: return "⇧ Shift"
        }
    }

    var flag: NSEvent.ModifierFlags? {
        switch self {
        case .off: return nil
        case .option: return .option
        case .command: return .command
        case .control: return .control
        case .shift: return .shift
        }
    }
}

/// iScroll 风格的全局鼠标滚动设置。默认关闭，不改变系统原有滚动行为。
enum MouseScrollAxis: String, CaseIterable, Identifiable {
    case never
    case vertical
    case horizontal
    case always

    var id: String { rawValue }

    var title: String {
        switch self {
        case .never: return "暂无"
        case .vertical: return "纵向滚动"
        case .horizontal: return "横向滚动"
        case .always: return "全部滚动"
        }
    }
}

/// 岛体外观皮肤：6 款零重合精选材质（2×3 网格展示；旧版已移除皮肤自动平滑迁移，不丢失配置）。
enum IslandSkin: String, CaseIterable, Identifiable {
    case liquidGlass
    case prismWave
    case aurora
    case darkGlass
    case glassLight
    case classicBlack

    var id: String { rawValue }

    var title: String {
        switch self {
        case .liquidGlass: return "液态玻璃"
        case .prismWave: return "虹彩光浪"
        case .aurora: return "极光夜幕"
        case .darkGlass: return "深空柔雾"
        case .glassLight: return "冰霜浅玻"
        case .classicBlack: return "经典纯黑"
        }
    }

    var detail: String {
        switch self {
        case .liquidGlass: return "苹果原生水滴透视光学材质，清澈无界、随指针轻柔折射"
        case .prismWave: return "收起静谧深黑，展开黑曜石渐透叠加五色流光波浪与指针点光"
        case .aurora: return "深邃极夜墨蓝玻璃，低饱和翡翠与星蓝极光丝带随指针缓动呼吸"
        case .darkGlass: return "顶黑无缝贴合刘海，下方柔雾磨砂融合封面淡彩与轻柔光标光晕"
        case .glassLight: return "通透浅色冰霜磨砂玻璃，透出桌面色彩配深墨高对比文字"
        case .classicBlack: return "纯黑极简岛体，与物理刘海彻底融为一体"
        }
    }

    /// 浅色底：有刘海的屏幕上，刘海本身仍是黑色的，会显示成岛中间的一块黑。
    var isLight: Bool { self == .glassLight }

    /// 需要跟随指针局部坐标驱动动态光影的皮肤。
    var tracksPointer: Bool {
        self == .liquidGlass || self == .prismWave || self == .aurora || self == .darkGlass
    }

    /// 自身内置封面/流光氛围融合，不依赖外层默认封面光斑（液态玻璃直接透视不叠糊光）。
    var usesOwnAmbient: Bool {
        self == .liquidGlass || self == .prismWave || self == .aurora || self == .darkGlass
    }

    /// 音乐进度条启用追光尾迹。
    var usesProgressGlow: Bool {
        self == .liquidGlass || self == .prismWave || self == .aurora || self == .darkGlass
    }

    /// 旧版本保存过的皮肤平滑迁移到对应新皮肤。
    static func migrate(_ raw: String?) -> IslandSkin {
        guard let raw else { return .darkGlass }
        switch raw {
        case "fluid": return .darkGlass
        case "transparent": return .liquidGlass
        case "cream": return .glassLight
        default: return IslandSkin(rawValue: raw) ?? .darkGlass
        }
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

/// 旧版展开面板尺寸档位：现在用「displaySizePercent」的连续滑杆代替，只用于迁移旧设置。
private enum LegacyIslandScale: String {
    case compact, standard, spacious

    var percent: Int {
        switch self {
        case .compact: return 90
        case .standard: return 100
        case .spacious: return 110
        }
    }
}

/// 给自检用：验证旧三档设置换算的百分比，不想把 LegacyIslandScale 本身公开出去。
enum LegacyIslandScaleForTest {
    static let compact = 90
    static let standard = 100
    static let spacious = 110
}

/// 小岛停靠在屏幕哪条边。有物理刘海的屏幕始终贴着刘海，只能是顶部；
/// 外接屏等无刘海屏幕上是悬浮胶囊，可以选顶部或底部。对应岛仔的 Dock（这里先做顶部 / 底部，左右两侧停靠还没做）。
enum DockEdge: String, CaseIterable, Identifiable {
    case top
    case bottom

    var id: String { rawValue }

    var title: String {
        switch self {
        case .top: return "顶部"
        case .bottom: return "底部"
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
    /// 展开后面板的缩放，80–140，step 5（100 = 原始大小）；收起时始终严丝合缝贴边，不受这个设置影响。
    @Published var islandSizePercent: Int {
        didSet { defaults.set(islandSizePercent, forKey: Keys.islandSizePercent) }
    }
    /// 停靠边：只有无刘海屏幕才能选底部，有刘海屏幕始终按顶部处理。
    @Published var dockEdge: DockEdge {
        didSet { defaults.set(dockEdge.rawValue, forKey: Keys.dockEdge) }
    }
    @Published var wingDirection: WingDirection {
        didSet { defaults.set(wingDirection.rawValue, forKey: Keys.wingDirection) }
    }
    @Published var pillHorizontalPosition: PillHorizontalPosition {
        didSet { defaults.set(pillHorizontalPosition.rawValue, forKey: Keys.pillHorizontalPosition) }
    }
    /// 药丸屏悬浮距顶微调（pt，0 表示自动贴合物理药丸）。
    @Published var pillTopInsetOffset: Double {
        didSet { defaults.set(pillTopInsetOffset, forKey: Keys.pillTopInsetOffset) }
    }
    /// 药丸屏收起宽度微调（pt，0 表示方案 A 紧贴物理药丸，调大可改成更宽的横向胶囊）。
    @Published var pillWidthOffset: Double {
        didSet { defaults.set(pillWidthOffset, forKey: Keys.pillWidthOffset) }
    }
    /// 药丸屏收起高度微调（pt，0 表示自动贴合物理药丸）。
    @Published var pillHeightOffset: Double {
        didSet { defaults.set(pillHeightOffset, forKey: Keys.pillHeightOffset) }
    }
    /// 药丸屏收起且无侧翼/提示/悬停时隐藏岛体底面，彻底零毛边且不与系统灵动岛冲突。
    @Published var pillHideWhenIdle: Bool {
        didSet { defaults.set(pillHideWhenIdle, forKey: Keys.pillHideWhenIdle) }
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
    /// 展开音乐页内显示右侧同步/滚动歌词区。
    @Published var showMusicLyrics: Bool {
        didSet { defaults.set(showMusicLyrics, forKey: Keys.showMusicLyrics) }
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
    /// 全局呼出/收起小岛热键。
    @Published var toggleHotKey: IslandHotKey {
        didSet { defaults.set(toggleHotKey.rawValue, forKey: Keys.toggleHotKey) }
    }
    /// 快捷键临时切换极简模式（收成细线）。
    @Published var minimalHotKey: IslandHotKey {
        didSet { defaults.set(minimalHotKey.rawValue, forKey: Keys.minimalHotKey) }
    }
    /// 仅点击展开（关闭悬停自动展开，减少经过菜单栏时误触）。
    @Published var clickToExpand: Bool {
        didSet { defaults.set(clickToExpand, forKey: Keys.clickToExpand) }
    }
    /// 极简模式下扩大感应热区，鼠标靠近细线即可唤醒。
    @Published var minimalHoverExpand: Bool {
        didSet { defaults.set(minimalHoverExpand, forKey: Keys.minimalHoverExpand) }
    }
    /// 常驻鼠标穿透开关（重启后记住用户选择，可从顶部菜单栏随时恢复）。
    @Published var mousePassthrough: Bool {
        didSet { defaults.set(mousePassthrough, forKey: Keys.mousePassthrough) }
    }
    /// 按住哪个修饰键时临时穿透鼠标点击。
    @Published var passthroughModifier: PassthroughModifier {
        didSet { defaults.set(passthroughModifier.rawValue, forKey: Keys.passthroughModifier) }
    }
    /// 全局鼠标滚动增强。需要辅助功能权限，默认关闭。
    @Published var mouseScrollEnabled: Bool {
        didSet { defaults.set(mouseScrollEnabled, forKey: Keys.mouseScrollEnabled) }
    }
    @Published var mouseScrollSmooth: Bool {
        didSet { defaults.set(mouseScrollSmooth, forKey: Keys.mouseScrollSmooth) }
    }
    /// 动画时长，单位为秒。设置页显示为 iScroll 风格的 0.1 倍数。
    @Published var mouseScrollAnimationDuration: Double {
        didSet {
            let clamped = min(max(mouseScrollAnimationDuration, 0.15), 0.6)
            if clamped != mouseScrollAnimationDuration {
                mouseScrollAnimationDuration = clamped
            } else {
                defaults.set(mouseScrollAnimationDuration, forKey: Keys.mouseScrollAnimationDuration)
            }
        }
    }
    @Published var mouseScrollSpeedGain: Double {
        didSet {
            let clamped = min(max(mouseScrollSpeedGain, 2), 7)
            if clamped != mouseScrollSpeedGain {
                mouseScrollSpeedGain = clamped
            } else {
                defaults.set(mouseScrollSpeedGain, forKey: Keys.mouseScrollSpeedGain)
            }
        }
    }
    @Published var mouseScrollStep: Double {
        didSet {
            let clamped = min(max(mouseScrollStep, 10), 60)
            if clamped != mouseScrollStep {
                mouseScrollStep = clamped
            } else {
                defaults.set(mouseScrollStep, forKey: Keys.mouseScrollStep)
            }
        }
    }
    @Published var mouseScrollReverse: Bool {
        didSet { defaults.set(mouseScrollReverse, forKey: Keys.mouseScrollReverse) }
    }
    @Published var mouseScrollDisableSmooth: MouseScrollAxis {
        didSet { defaults.set(mouseScrollDisableSmooth.rawValue, forKey: Keys.mouseScrollDisableSmooth) }
    }
    @Published var mouseScrollAcceleration: Bool {
        didSet { defaults.set(mouseScrollAcceleration, forKey: Keys.mouseScrollAcceleration) }
    }
    /// 默认打开的音乐软件 bundleID（空字符串 = 自动优先上次播放 / 已安装常用播放器）。
    @Published var preferredMusicApp: String {
        didSet { defaults.set(preferredMusicApp, forKey: Keys.preferredMusicApp) }
    }
    /// 本地 MCP 助手接口开关（默认关闭，开启后仅监听 127.0.0.1）。
    @Published var mcpEnabled: Bool {
        didSet { defaults.set(mcpEnabled, forKey: Keys.mcpEnabled) }
    }
    /// 本地 MCP HTTP 端口（默认 18421）。
    @Published var mcpPort: Int {
        didSet { defaults.set(mcpPort, forKey: Keys.mcpPort) }
    }
    @Published var collapsedLyricsPlacement: CollapsedLyricsPlacement {
        didSet {
            defaults.set(collapsedLyricsPlacement.rawValue, forKey: Keys.collapsedLyricsPlacement)
            if collapsedLyricsPlacement != .hidden {
                lastCollapsedLyricsPlacement = collapsedLyricsPlacement
                defaults.set(collapsedLyricsPlacement.rawValue, forKey: Keys.lastCollapsedLyricsPlacement)
            }
        }
    }
    /// 记录最近一次开启收起态单行歌词时的位置，方便在音乐页一键开关后恢复原位置。
    private(set) var lastCollapsedLyricsPlacement: CollapsedLyricsPlacement

    /// 在音乐页快捷开关收起态单行歌词：开启时切为关闭，关闭时恢复上次选中的显示位置。
    func toggleCollapsedLyrics() {
        if collapsedLyricsPlacement == .hidden {
            collapsedLyricsPlacement = lastCollapsedLyricsPlacement == .hidden ? .menuBarLeft : lastCollapsedLyricsPlacement
        } else {
            collapsedLyricsPlacement = .hidden
        }
    }
    /// 展开页排序（IslandPage.rawValue 列表）。
    @Published var pageOrder: [String] {
        didSet { defaults.set(pageOrder, forKey: Keys.pageOrder) }
    }
    /// 隐藏的展开页（IslandPage.rawValue 列表）。
    @Published var disabledPages: [String] {
        didSet { defaults.set(disabledPages, forKey: Keys.disabledPages) }
    }
    /// 功能关着时，连它在设置侧栏、页面管理里的入口也一起藏起来（IslandPage.rawValue 列表）。
    /// 功能重新打开时自动从这里移除。
    @Published private(set) var hiddenSettingsPages: [String] {
        didSet { defaults.set(hiddenSettingsPages, forKey: Keys.hiddenSettingsPages) }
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
    /// 在「设备」页检测并显示 2.4G 无线接收器与外接有线鼠标/键盘。
    @Published var detectExternalPeripherals: Bool {
        didSet { defaults.set(detectExternalPeripherals, forKey: Keys.detectExternalPeripherals) }
    }
    /// 前台应用全屏时隐藏小岛（验证码和日程提醒照常弹出）。
    @Published var hideInFullscreen: Bool {
        didSet { defaults.set(hideInFullscreen, forKey: Keys.hideInFullscreen) }
    }
    @Published var avoidOverlappingWindows: Bool {
        didSet { defaults.set(avoidOverlappingWindows, forKey: Keys.avoidOverlappingWindows) }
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
        static let islandSizePercent = "islandSizePercent"
        static let dockEdge = "dockEdge"
        static let islandOutline = "islandOutline"
        static let wingDirection = "wingDirection"
        static let pillHorizontalPosition = "pillHorizontalPosition"
        static let pillTopInsetOffset = "pillTopInsetOffset"
        static let pillWidthOffset = "pillWidthOffset"
        static let pillHeightOffset = "pillHeightOffset"
        static let pillHideWhenIdle = "pillHideWhenIdle"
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
        static let showMusicLyrics = "showMusicLyrics"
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
        static let toggleHotKey = "toggleHotKey"
        static let minimalHotKey = "minimalHotKey"
        static let clickToExpand = "clickToExpand"
        static let minimalHoverExpand = "minimalHoverExpand"
        static let mousePassthrough = "mousePassthrough"
        static let passthroughModifier = "passthroughModifier"
        static let mouseScrollEnabled = "mouseScrollEnabled"
        static let mouseScrollSmooth = "mouseScrollSmooth"
        static let mouseScrollAnimationDuration = "mouseScrollAnimationDuration"
        static let mouseScrollSpeedGain = "mouseScrollSpeedGain"
        static let mouseScrollStep = "mouseScrollStep"
        static let mouseScrollReverse = "mouseScrollReverse"
        static let mouseScrollDisableSmooth = "mouseScrollDisableSmooth"
        static let mouseScrollAcceleration = "mouseScrollAcceleration"
        static let preferredMusicApp = "preferredMusicApp"
        static let mcpEnabled = "mcpEnabled"
        static let mcpPort = "mcpPort"
        static let showCollapsedLyrics = "showCollapsedLyrics"
        static let collapsedLyricsPlacement = "collapsedLyricsPlacement"
        static let lastCollapsedLyricsPlacement = "lastCollapsedLyricsPlacement"
        static let pageOrder = "pageOrder"
        static let disabledPages = "disabledPages"
        static let hiddenSettingsPages = "hiddenSettingsPages"
        static let calendarReminders = "calendarReminders"
        static let hideInFullscreen = "hideInFullscreen"
        static let avoidOverlappingWindows = "avoidOverlappingWindows"
        static let peekOnBluetoothConnect = "peekOnBluetoothConnect"
        static let peekOnBluetoothDisconnect = "peekOnBluetoothDisconnect"
        static let bluetoothLowBattery = "bluetoothLowBattery"
        static let detectExternalPeripherals = "detectExternalPeripherals"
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
        if let saved = defaults.object(forKey: Keys.islandSizePercent) as? Int {
            islandSizePercent = saved
        } else {
            // 迁移旧的三档设置。
            islandSizePercent = LegacyIslandScale(rawValue: defaults.string(forKey: Keys.islandScale) ?? "")?.percent ?? 100
        }
        dockEdge = DockEdge(rawValue: defaults.string(forKey: Keys.dockEdge) ?? "") ?? .top
        islandOutline = IslandOutline(rawValue: defaults.string(forKey: Keys.islandOutline) ?? "") ?? .pill
        wingDirection = WingDirection(rawValue: defaults.string(forKey: Keys.wingDirection) ?? "") ?? .leftOnly
        pillHorizontalPosition = PillHorizontalPosition(rawValue: defaults.string(forKey: Keys.pillHorizontalPosition) ?? "") ?? .center
        pillTopInsetOffset = min(max(defaults.object(forKey: Keys.pillTopInsetOffset) as? Double ?? 0, -6), 8)
        pillWidthOffset = min(max(defaults.object(forKey: Keys.pillWidthOffset) as? Double ?? 0, -10), 60)
        pillHeightOffset = min(max(defaults.object(forKey: Keys.pillHeightOffset) as? Double ?? 0, -4), 8)
        pillHideWhenIdle = defaults.object(forKey: Keys.pillHideWhenIdle) as? Bool ?? true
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
        showMusicLyrics = defaults.object(forKey: Keys.showMusicLyrics) as? Bool ?? true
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
        toggleHotKey = IslandHotKey(rawValue: defaults.string(forKey: Keys.toggleHotKey) ?? "") ?? .optionSpace
        minimalHotKey = IslandHotKey(rawValue: defaults.string(forKey: Keys.minimalHotKey) ?? "") ?? .off
        clickToExpand = defaults.object(forKey: Keys.clickToExpand) as? Bool ?? false
        minimalHoverExpand = defaults.object(forKey: Keys.minimalHoverExpand) as? Bool ?? true
        mousePassthrough = defaults.object(forKey: Keys.mousePassthrough) as? Bool ?? false
        passthroughModifier = PassthroughModifier(rawValue: defaults.string(forKey: Keys.passthroughModifier) ?? "") ?? .option
        mouseScrollEnabled = defaults.object(forKey: Keys.mouseScrollEnabled) as? Bool ?? false
        mouseScrollSmooth = defaults.object(forKey: Keys.mouseScrollSmooth) as? Bool ?? true
        mouseScrollAnimationDuration = min(max(defaults.object(forKey: Keys.mouseScrollAnimationDuration) as? Double ?? 0.39, 0.15), 0.6)
        mouseScrollSpeedGain = min(max(defaults.object(forKey: Keys.mouseScrollSpeedGain) as? Double ?? 5, 2), 7)
        mouseScrollStep = min(max(defaults.object(forKey: Keys.mouseScrollStep) as? Double ?? 35, 10), 60)
        mouseScrollReverse = defaults.object(forKey: Keys.mouseScrollReverse) as? Bool ?? false
        mouseScrollDisableSmooth = MouseScrollAxis(rawValue: defaults.string(forKey: Keys.mouseScrollDisableSmooth) ?? "") ?? .never
        mouseScrollAcceleration = defaults.object(forKey: Keys.mouseScrollAcceleration) as? Bool ?? false
        preferredMusicApp = defaults.string(forKey: Keys.preferredMusicApp) ?? ""
        mcpEnabled = defaults.object(forKey: Keys.mcpEnabled) as? Bool ?? false
        let savedPort = defaults.object(forKey: Keys.mcpPort) as? Int ?? MCPServer.defaultPort
        mcpPort = MCPServer.clampPort(savedPort)
        let initialPlacement: CollapsedLyricsPlacement
        if let savedPlacement = defaults.string(forKey: Keys.collapsedLyricsPlacement).flatMap(CollapsedLyricsPlacement.init(rawValue:)) {
            initialPlacement = savedPlacement
        } else if defaults.object(forKey: Keys.showCollapsedLyrics) as? Bool == false {
            initialPlacement = .hidden
        } else {
            initialPlacement = .menuBarLeft
        }
        let savedLast = defaults.string(forKey: Keys.lastCollapsedLyricsPlacement).flatMap(CollapsedLyricsPlacement.init(rawValue:))
        if initialPlacement != .hidden {
            lastCollapsedLyricsPlacement = initialPlacement
        } else if let savedLast, savedLast != .hidden {
            lastCollapsedLyricsPlacement = savedLast
        } else {
            lastCollapsedLyricsPlacement = .menuBarLeft
        }
        collapsedLyricsPlacement = initialPlacement
        pageOrder = Self.normalizedOrder(defaults.stringArray(forKey: Keys.pageOrder) ?? [])
        disabledPages = defaults.stringArray(forKey: Keys.disabledPages) ?? []
        hiddenSettingsPages = defaults.stringArray(forKey: Keys.hiddenSettingsPages) ?? []
        calendarReminders = defaults.object(forKey: Keys.calendarReminders) as? Bool ?? true
        hideInFullscreen = defaults.object(forKey: Keys.hideInFullscreen) as? Bool ?? true
        avoidOverlappingWindows = defaults.bool(forKey: Keys.avoidOverlappingWindows)
        peekOnBluetoothConnect = defaults.object(forKey: Keys.peekOnBluetoothConnect) as? Bool ?? true
        peekOnBluetoothDisconnect = defaults.object(forKey: Keys.peekOnBluetoothDisconnect) as? Bool ?? true
        bluetoothLowBattery = defaults.object(forKey: Keys.bluetoothLowBattery) as? Int ?? 20
        detectExternalPeripherals = defaults.object(forKey: Keys.detectExternalPeripherals) as? Bool ?? true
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
            // 重新打开功能时，它在设置里的入口也跟着恢复。
            if hiddenSettingsPages.contains(page.rawValue) {
                hiddenSettingsPages = hiddenSettingsPages.filter { $0 != page.rawValue }
            }
        } else {
            // 至少保留一个启用页面，避免展开后空白。
            let remaining = orderedPages.filter { $0 != page && !next.contains($0.rawValue) }
            guard !remaining.isEmpty else { return }
            next.insert(page.rawValue)
        }
        disabledPages = orderedPages.map(\.rawValue).filter { next.contains($0) }
    }

    /// 这个功能在设置侧栏、页面管理里是不是藏起来了（仍然可以通过「显示入口」找回）。
    func isSettingsHidden(_ page: IslandPage) -> Bool {
        hiddenSettingsPages.contains(page.rawValue)
    }

    /// 藏起设置入口：功能还开着时先关掉它（不能一边用一边把设置藏起来）；已经关着就只藏入口。
    /// 显示入口：只是把它放回列表，不会顺带打开功能。
    func setSettingsHidden(_ page: IslandPage, hidden: Bool) {
        if hidden, isPageEnabled(page) {
            setPage(page, enabled: false)
            // 只剩这一页时关不掉，也就不能把它的入口藏起来（不然连打开它的地方都找不到了）。
            guard !isPageEnabled(page) else { return }
        }
        var next = Set(hiddenSettingsPages)
        if hidden { next.insert(page.rawValue) } else { next.remove(page.rawValue) }
        hiddenSettingsPages = orderedPages.map(\.rawValue).filter { next.contains($0) }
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
        hiddenSettingsPages = []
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
