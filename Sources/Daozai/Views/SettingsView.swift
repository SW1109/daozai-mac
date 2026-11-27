import AppKit
import SwiftUI

/// 设置窗口当前在哪一页。分组和顺序沿用岛仔：「岛仔」放通用、外观、位置、页面管理，「功能」放各个功能页，「关于」单独在底部。
@MainActor
final class SettingsNavigation: ObservableObject {
    enum Tab: String, Hashable, CaseIterable, Identifiable {
        case general, appearance, position, pages
        case music, focus, todo, shelf, messages, mail, agenda, codes, quota, weather, performance, devices
        case about

        var id: String { rawValue }

        static let island: [Tab] = [.general, .appearance, .position, .pages]
        static let features: [Tab] = [.music, .focus, .todo, .shelf, .messages, .mail, .agenda, .codes, .quota, .weather, .performance, .devices]

        var title: String {
            switch self {
            case .general: return "通用"
            case .appearance: return "外观"
            case .position: return "位置"
            case .pages: return "页面管理"
            case .music: return "音乐"
            case .focus: return "专注与健康"
            case .todo: return "待办"
            case .shelf: return "置物与剪贴板"
            case .mail: return "邮箱"
            case .messages: return "消息提醒"
            case .agenda: return "日程"
            case .codes: return "验证码"
            case .quota: return "AI 额度"
            case .weather: return "天气"
            case .performance: return "系统性能"
            case .devices: return "无线设备"
            case .about: return "关于"
            }
        }

        var symbol: String {
            switch self {
            case .general: return "gearshape.fill"
            case .appearance: return "paintpalette.fill"
            case .position: return "rectangle.topthird.inset.filled"
            case .pages: return "square.grid.2x2.fill"
            case .music: return "music.note"
            case .focus: return "timer"
            case .todo: return "checklist"
            case .shelf: return "tray.full.fill"
            case .mail: return "envelope.fill"
            case .messages: return "bell.badge.fill"
            case .agenda: return "calendar"
            case .codes: return "key.fill"
            case .quota: return "chart.pie.fill"
            case .weather: return "cloud.sun.fill"
            case .performance: return "waveform.path.ecg"
            case .devices: return "headphones"
            case .about: return "info"
            }
        }

        /// 与岛仔 assets/settings-icons/system 同一套底色。
        var color: Color {
            switch self {
            case .general: return Color(hex: 0x85878D)
            case .appearance: return Color(hex: 0x8B5CF6)
            case .position: return Color(hex: 0x5B6EE1)
            case .pages: return Color(hex: 0x5084D2)
            case .music: return Color(hex: 0xFA3E72)
            case .focus: return Color(hex: 0xFF8A30)
            case .todo: return Color(hex: 0x23C575)
            case .shelf: return Color(hex: 0x5B6EE1)
            case .mail: return Color(hex: 0x14A3A3)
            case .messages: return Color(hex: 0x299CEC)
            case .agenda: return Color(hex: 0xF08A24)
            case .codes: return Color(hex: 0x14A3A3)
            case .quota: return Color(hex: 0x3D8F65)
            case .weather: return Color(hex: 0x4C9BE8)
            case .performance: return Color(hex: 0x207C80)
            case .devices: return Color(hex: 0x2F7DF6)
            case .about: return Color(hex: 0x777B85)
            }
        }

        /// 功能页对应的岛上页面。
        var page: IslandPage? {
            switch self {
            case .music: return .music
            case .focus: return .focus
            case .todo: return .todo
            case .shelf: return .shelf
            case .mail: return .mail
            case .messages: return .messages
            case .agenda: return .agenda
            case .codes: return .codes
            case .quota: return .quota
            case .weather: return .weather
            case .performance: return .performance
            case .devices: return .devices
            default: return nil
            }
        }

        /// 岛上某一页对应的设置页（健康并在「专注与健康」，今日页没有单独设置，打开通用）。
        static func forPage(_ page: IslandPage) -> Tab {
            if page == .health { return .focus }
            return features.first { $0.page == page } ?? .general
        }

        var summary: String {
            switch self {
            case .music: return "正在播放、歌词与播放控制"
            case .focus: return "番茄专注、喝水和久坐提醒"
            case .todo: return "一次性和每周重复的待办，到点提醒"
            case .shelf: return "文件临时放在岛上，找回最近复制的文字"
            case .mail: return "收邮件、读全文、识别验证码"
            case .messages: return "微信、QQ、飞书等应用的未读提醒"
            case .agenda: return "月历、系统日历里的日程，可以在岛上新建"
            case .codes: return "邮件和短信里的验证码，点按复制"
            case .quota: return "Codex、Claude、Kimi 等 AI 服务的剩余额度"
            case .weather: return "实况与七日预报"
            case .performance: return "查看硬件负载和实时吞吐量"
            case .devices: return "蓝牙耳机、键盘、鼠标的电量"
            default: return ""
            }
        }
    }

    @Published var tab: Tab = .general
    @Published var hovered: Tab?
    @Published var expanded: Set<String> = []

    /// 可折叠区域的展开状态（不持久化）。
    func expansion(_ key: String) -> Binding<Bool> {
        Binding(
            get: { self.expanded.contains(key) },
            set: { open in
                if open { self.expanded.insert(key) } else { self.expanded.remove(key) }
            }
        )
    }
}

extension Color {
    init(hex: UInt32) {
        self.init(red: Double((hex >> 16) & 0xFF) / 255, green: Double((hex >> 8) & 0xFF) / 255, blue: Double(hex & 0xFF) / 255)
    }
}

extension IslandPage {
    /// 页面管理里的图标底色，与对应设置页一致。
    var settingsColor: Color {
        switch self {
        case .music: return Color(hex: 0xFA3E72)
        case .messages: return Color(hex: 0x299CEC)
        case .agenda: return Color(hex: 0xF08A24)
        case .codes: return Color(hex: 0x14A3A3)
        case .weather: return Color(hex: 0x4C9BE8)
        case .devices: return Color(hex: 0x2F7DF6)
        case .performance: return Color(hex: 0x207C80)
        case .quota: return Color(hex: 0x3D8F65)
        case .today: return Color(hex: 0x85878D)
        case .todo: return Color(hex: 0x23C575)
        case .focus: return Color(hex: 0xFF8A30)
        case .health: return Color(hex: 0x2FB35A)
        case .shelf: return Color(hex: 0x5B6EE1)
        case .mail: return Color(hex: 0x14A3A3)
        }
    }
}

/// 当前可用显示器列表（屏幕插拔时自动更新）。
@MainActor
final class ScreenListState: ObservableObject {
    @Published private(set) var screens: [ScreenChoice] = ScreenLocator.availableScreens()
    private var observer: NSObjectProtocol?

    init() {
        observer = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
    }

    deinit {
        if let observer {
            NotificationCenter.default.removeObserver(observer)
        }
    }

    func refresh() {
        screens = ScreenLocator.availableScreens()
    }
}

/// 设置窗口：左侧分组侧栏，右侧页面标题 + 卡片。界面状态都放在 ObservableObject 里，不用 @State（只装 Command Line Tools 时没有 SwiftUI 宏插件）。
struct SettingsView: View {
    @ObservedObject var navigation: SettingsNavigation
    let model: IslandModel
    let loginItem: LoginItemState
    let mailForm: MailAccountForm
    let citySearch: WeatherCitySearch
    let qweatherForm: QWeatherForm
    let quotaForm: QuotaAddForm
    let quotaScan: QuotaScanState
    let quotaEdit: QuotaEditState
    let screenList: ScreenListState
    let todoEditor: TodoEditor

    var body: some View {
        HStack(spacing: 0) {
            SettingsSidebar(navigation: navigation)
                .frame(width: 196)
            VStack(alignment: .leading, spacing: 0) {
                Text(navigation.tab.title)
                    .font(.system(size: 18, weight: .bold))
                    .foregroundStyle(SettingsPalette.primary)
                    .padding(.horizontal, 26)
                    .padding(.top, 22)
                    .padding(.bottom, 8)
                    .id("title-\(navigation.tab.rawValue)")
                    .transition(.opacity)
                ScrollView(.vertical) {
                    page
                        .padding(.horizontal, 24)
                        .padding(.top, 4)
                        .padding(.bottom, 28)
                        .id(navigation.tab)
                        .transition(.asymmetric(
                            insertion: AnyTransition.opacity.combined(with: .offset(y: 6)),
                            removal: AnyTransition.opacity
                        ))
                }
                .scrollIndicators(.automatic)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(SettingsPalette.canvas)
        }
        .frame(minWidth: 680, minHeight: 500)
        .ignoresSafeArea()
        .animation(.easeOut(duration: 0.2), value: navigation.tab)
    }

    @ViewBuilder
    private var page: some View {
        switch navigation.tab {
        case .general:
            GeneralSettings(prefs: model.prefs, loginItem: loginItem, model: model)
        case .appearance:
            AppearanceSettings(prefs: model.prefs, navigation: navigation)
        case .position:
            PositionSettings(prefs: model.prefs, model: model, screenList: screenList)
        case .pages:
            PagesSettings(prefs: model.prefs)
        case .music:
            MusicSettings(prefs: model.prefs, player: model.nowPlaying, model: model)
        case .focus:
            FocusHealthSettings(focus: model.focus, health: model.health, prefs: model.prefs, model: model)
        case .shelf:
            ShelfSettings(shelf: model.shelf, clipboard: model.clipboard, prefs: model.prefs, model: model)
        case .todo:
            TodoSettings(store: model.todos, editor: todoEditor, prefs: model.prefs, navigation: navigation, model: model)
        case .messages:
            MessageSettings(prefs: model.prefs, unread: model.unread, model: model)
        case .agenda:
            AgendaSettings(prefs: model.prefs, calendar: model.calendar, model: model)
        case .codes:
            CodeSettings(prefs: model.prefs, codes: model.codes, mail: model.mail, navigation: navigation, model: model)
        case .mail:
            MailSettings(prefs: model.prefs, mail: model.mail, form: mailForm, model: model)
        case .quota:
            SettingsStack {
                SettingsFeatureHeader(tab: .quota, prefs: model.prefs, model: model)
                QuotaSettings(quota: model.quota, form: quotaForm, clock: model.clock, scan: quotaScan, editState: quotaEdit)
            }
        case .weather:
            WeatherSettings(weather: model.weather, search: citySearch, prefs: model.prefs, model: model, form: qweatherForm)
        case .performance:
            PerformanceSettings(prefs: model.prefs, model: model)
        case .devices:
            DeviceSettings(prefs: model.prefs, bluetooth: model.bluetooth, model: model)
        case .about:
            AboutSettings(updater: model.updater)
        }
    }
}

// MARK: - 侧栏

struct SettingsSidebar: View {
    @ObservedObject var navigation: SettingsNavigation

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            // 给左上角的红绿灯留位置。
            Color.clear.frame(height: 40)
            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 2) {
                    groupLabel("岛仔")
                    ForEach(SettingsNavigation.Tab.island) { row($0) }
                    groupLabel("功能").padding(.top, 8)
                    ForEach(SettingsNavigation.Tab.features) { row($0) }
                }
            }
            Rectangle()
                .fill(SettingsPalette.separator)
                .frame(height: 1)
                .padding(.horizontal, 4)
                .padding(.vertical, 8)
            row(.about)
        }
        .padding(.horizontal, 10)
        .padding(.bottom, 12)
        .frame(maxHeight: .infinity, alignment: .top)
        .background(SettingsPalette.sidebar)
    }

    private func groupLabel(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 11))
            .foregroundStyle(SettingsPalette.groupLabel)
            .padding(.leading, 8)
            .padding(.bottom, 3)
    }

    private func row(_ tab: SettingsNavigation.Tab) -> some View {
        let selected = navigation.tab == tab
        let hovered = navigation.hovered == tab
        return Button {
            navigation.tab = tab
        } label: {
            HStack(spacing: 10) {
                SettingsIconTile(symbol: tab.symbol, color: tab.color, size: 22)
                Text(tab.title)
                    .font(.system(size: 13, weight: selected ? .medium : .regular))
                    .foregroundStyle(SettingsPalette.primary.opacity(selected ? 1 : 0.88))
                    .lineLimit(1)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 8)
            .frame(height: 30)
            .background(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(selected ? SettingsPalette.sidebarSelected : (hovered ? SettingsPalette.sidebarHover : Color.clear))
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { inside in
            if inside {
                navigation.hovered = tab
            } else if navigation.hovered == tab {
                navigation.hovered = nil
            }
        }
        .animation(.easeOut(duration: 0.12), value: hovered)
    }
}

/// 功能页顶部的卡片：图标、名称、说明、开启状态，以及「在岛上打开」。
/// 开关统一在「页面管理」；页面隐藏时这里给出「开启」入口。
struct SettingsFeatureHeader: View {
    let tab: SettingsNavigation.Tab
    @ObservedObject var prefs: Preferences
    let model: IslandModel

    var body: some View {
        let page = tab.page ?? .today
        let on = prefs.isPageEnabled(page)
        SettingsCard {
            HStack(spacing: 12) {
                SettingsIconTile(symbol: tab.symbol, color: tab.color, size: 36)
                VStack(alignment: .leading, spacing: 2) {
                    Text(tab.title)
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(SettingsPalette.primary)
                    Text(tab.summary)
                        .font(.system(size: 11.5))
                        .foregroundStyle(SettingsPalette.secondary)
                }
                Spacer(minLength: 8)
                SettingsStateChip(on: on)
                if on {
                    Button("在岛上打开") { model.openPage(page) }
                        .buttonStyle(SettingsButtonStyle())
                } else {
                    Button("开启") {
                        withAnimation(.spring(response: 0.3, dampingFraction: 0.85)) { prefs.setPage(page, enabled: true) }
                    }
                    .buttonStyle(SettingsButtonStyle(prominent: true))
                }
            }
            if !on {
                SettingsHint("「\(page.title)」页已在岛上隐藏；后台的提醒和刷新照常工作。可以在「页面管理」里调整顺序和显隐。", color: SettingsPalette.warning)
            }
        }
        .padding(.bottom, 4)
    }
}

/// 可点选的标签：选中时绿色底，未选时描边灰字。
struct SettingsChip: View {
    let title: String
    let on: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 5) {
                if on {
                    Image(systemName: "checkmark")
                        .font(.system(size: 10, weight: .bold))
                        .transition(.scale.combined(with: .opacity))
                }
                Text(title).font(.system(size: 12))
            }
            .foregroundStyle(on ? SettingsPalette.chipOnText : SettingsPalette.secondary)
            .padding(.horizontal, 12)
            .frame(height: 26)
            .background(Capsule().fill(on ? SettingsPalette.chipOnFill : Color.clear))
            .overlay(Capsule().strokeBorder(on ? Color.clear : SettingsPalette.separator, lineWidth: 1))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .animation(.spring(response: 0.25, dampingFraction: 0.8), value: on)
    }
}

/// 滑杆行：标签 + 滑杆 + 当前值。
private struct SettingsSliderRow: View {
    let title: String
    @Binding var value: Double
    let range: ClosedRange<Double>

    var body: some View {
        SettingsRow(title) {
            HStack(spacing: 10) {
                Slider(value: $value, in: range)
                Text(String(format: "%.2f 秒", value))
                    .font(.system(size: 12))
                    .monospacedDigit()
                    .foregroundStyle(SettingsPalette.secondary)
                    .frame(width: 56, alignment: .trailing)
            }
        }
    }
}

// MARK: - 通用

struct GeneralSettings: View {
    @ObservedObject var prefs: Preferences
    @ObservedObject var loginItem: LoginItemState
    @ObservedObject var model: IslandModel

    var body: some View {
        SettingsStack {
            SettingsSection("系统") {
                SettingToggle("登录时启动", detail: "开机后岛仔自动出现在刘海处", isOn: Binding(
                    get: { loginItem.isEnabled },
                    set: { loginItem.set($0) }
                ))
                if let error = loginItem.error {
                    SettingsHint(error, color: .red)
                }
            }

            SettingsSection("交互") {
                SettingsSliderRow(title: "悬停展开", value: $prefs.hoverDelay, range: 0.05...0.8)
                SettingsSliderRow(title: "移开收起", value: $prefs.leaveDelay, range: 0.05...0.8)
                SettingsHint("展开后点顶栏的图钉可以保持展开，按 Esc 收起；左右滑动触控板，或在顶栏、底部切换条上滚动滚轮可以翻页。")
            }

            SettingsSection("提示") {
                SettingToggle("接通或断开电源", isOn: $prefs.peekOnPowerChange)
                SettingsDivider()
                SettingToggle("调节音量、切换输出设备", detail: "连续调节时提示原地更新，不会反复弹出", isOn: $prefs.peekOnVolumeChange)
                SettingsDivider()
                SettingToggle("大写锁定", isOn: $prefs.peekOnCapsLock)
                SettingsDivider()
                SettingToggle("切换输入法", isOn: $prefs.peekOnInputSourceChange)
                SettingsDivider()
                SettingToggle("网络断开或恢复", isOn: $prefs.peekOnNetworkChange)
                SettingsDivider()
                SettingsRow("电脑电量低") {
                    Picker("", selection: $prefs.batteryLowThreshold) {
                        Text("不提醒").tag(0)
                        ForEach([10, 15, 20, 30], id: \.self) { value in
                            Text("低于 \(value)%").tag(value)
                        }
                    }
                    .labelsHidden()
                    .fixedSize()
                }
            }

            SettingsSection("全屏应用") {
                SettingToggle("前台应用全屏时隐藏小岛",
                              detail: "当前前台应用：\(model.frontmostFullscreen ? "全屏" : "未全屏")。隐藏后不挡全屏应用顶部的工具栏，验证码和日程提醒仍会弹出。",
                              isOn: $prefs.hideInFullscreen)
            }

            SettingsSection("隐私") {
                SettingToggle("在截图和录屏中隐藏小岛", detail: "部分基于 ScreenCaptureKit 的录屏工具可能不遵守这项设置。", isOn: $prefs.hideFromCapture)
            }
        }
    }
}

// MARK: - 外观

struct AppearanceSettings: View {
    @ObservedObject var prefs: Preferences
    @ObservedObject var navigation: SettingsNavigation

    var body: some View {
        SettingsStack {
            SettingsSection("小岛皮肤") {
                HStack(spacing: 12) {
                    ForEach(IslandSkin.allCases) { skin in
                        SkinPreview(skin: skin, selected: prefs.skin == skin) {
                            withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) { prefs.skin = skin }
                        }
                    }
                }
                SettingsDivider()
                SettingToggle("放歌时透出封面主色", detail: "岛体左上角透出一点专辑封面的颜色，律动条也跟着变色，切歌时缓慢过渡。", isOn: $prefs.albumAmbientGlow)
            }

            SettingsSection("大小") {
                SettingsRow("展开大小") {
                    SettingsSegmented(selection: $prefs.islandScale, options: IslandScale.allCases.map { ($0, $0.title) })
                }
                SettingsHint("收起时始终严丝合缝地贴着刘海，这里只调整展开后的面板。")
            }

            SettingsSection("设置窗口") {
                SettingsRow("外观") {
                    SettingsSegmented(selection: $prefs.settingsAppearance, options: SettingsAppearance.allCases.map { ($0, $0.title) })
                }
                SettingsHint("只影响这个设置窗口，小岛永远是深色。")
            }

            SettingsSection("动效") {
                SettingsHint("悬停时岛体先轻轻鼓起，展开后内容依次浮现，切页按方向滑入，提示从刘海里弹出，歌词换句上下滑动。")
                HStack {
                    SettingsHint(Motion.reduced ? "系统已打开「减少动态效果」，现在只用简短的淡入淡出。" : "打开系统的「减少动态效果」后，会换成简短的淡入淡出。")
                    Button("辅助功能设置…") {
                        if let url = URL(string: "x-apple.systempreferences:com.apple.Accessibility-Settings.extension?Display") {
                            NSWorkspace.shared.open(url)
                        }
                    }
                    .fixedSize()
                }
            }
        }
    }
}

/// 皮肤预览：一小块「桌面 + 菜单栏」，上面画一座小岛。
struct SkinPreview: View {
    let skin: IslandSkin
    let selected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 8) {
                ZStack(alignment: .top) {
                    LinearGradient(colors: [Color(hex: 0x4A6FD8), Color(hex: 0xC85C8E), Color(hex: 0xF0A35E)],
                                   startPoint: .topLeading, endPoint: .bottomTrailing)
                    Rectangle()
                        .fill(Color.white.opacity(0.22))
                        .frame(height: 10)
                    island
                        .frame(width: 118, height: 42)
                }
                .frame(height: 78)
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))

                HStack {
                    Text(skin.title)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(SettingsPalette.primary)
                    Spacer()
                    Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                        .font(.system(size: 14))
                        .foregroundStyle(selected ? SettingsPalette.green : SettingsPalette.hint)
                }
                Text(skin.detail)
                    .font(.system(size: 11))
                    .foregroundStyle(SettingsPalette.secondary)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(SettingsPalette.canvas))
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(selected ? SettingsPalette.green : SettingsPalette.separator, lineWidth: selected ? 2 : 1)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private var island: some View {
        let shape = IslandShape(flare: 5, flareHeight: 5, radius: 11)
        switch skin {
        case .classicBlack:
            shape.fill(Color.black)
        case .darkGlass:
            ZStack {
                Rectangle().fill(.ultraThinMaterial)
                LinearGradient(colors: [Color.black, Color.black.opacity(0.7), Color.black.opacity(0.35)], startPoint: .top, endPoint: .bottom)
            }
            .environment(\.colorScheme, .dark)
            .clipShape(shape)
            .overlay(shape.stroke(Color.white.opacity(0.12), lineWidth: 0.8).clipShape(shape))
        }
    }
}

// MARK: - 位置

struct PositionSettings: View {
    @ObservedObject var prefs: Preferences
    @ObservedObject var model: IslandModel
    @ObservedObject var screenList: ScreenListState

    private var selectedScreenID: Binding<UInt32> {
        Binding(
            get: {
                if prefs.preferredScreenID != 0 { return prefs.preferredScreenID }
                return screenList.screens.first?.id ?? 0
            },
            set: { id in
                prefs.preferredScreenID = id
                if let match = screenList.screens.first(where: { $0.id == id }) {
                    prefs.preferredScreenName = match.name
                }
            }
        )
    }

    var body: some View {
        SettingsStack {
            SettingsSection("显示在") {
                SettingsRow("显示器") {
                    Picker("", selection: $prefs.displayMode) {
                        ForEach(DisplayMode.allCases) { mode in
                            Text(mode.title).tag(mode)
                        }
                    }
                    .labelsHidden()
                    .fixedSize()
                }
                if prefs.displayMode == .specific {
                    SettingsRow("指定显示器") {
                        Picker("", selection: selectedScreenID) {
                            ForEach(screenList.screens) { screen in
                                Text(screen.summary).tag(screen.id)
                            }
                        }
                        .labelsHidden()
                        .fixedSize()
                    }
                    if !screenList.screens.contains(where: { $0.id == prefs.preferredScreenID || (!$0.name.isEmpty && $0.name == prefs.preferredScreenName) }),
                       !prefs.preferredScreenName.isEmpty {
                        SettingsHint("已保存的「\(prefs.preferredScreenName)」当前未连接，暂时使用主显示器。", color: SettingsPalette.warning)
                    }
                }
                if !model.geometry.hasNotch {
                    SettingsRow("胶囊位置") {
                        SettingsSegmented(selection: $prefs.pillHorizontalPosition, options: [(.center, "顶部居中"), (.left, "顶部偏左")])
                    }
                }
                if !model.geometry.hasNotch {
                    SettingToggle("OLED 像素偏移", detail: "外接 OLED 显示器用：收起静止时胶囊每 45 秒左右挪 1 像素（最多 3 像素），减轻长时间显示留下的残影", isOn: $prefs.oledShift)
                }
                SettingsHint("小岛只停靠在屏幕顶部。刘海屏上岛体始终对准刘海；外接屏上是悬浮胶囊，可以放到偏左的位置避开右边的状态栏图标。")
            }

            SettingsSection("收起时") {
                SettingToggle("允许伸出翅膀", detail: "关闭后收起时完全贴合刘海，什么都不显示", isOn: $prefs.showCollapsedWings)
                if prefs.showCollapsedWings {
                    SettingsDivider()
                    SettingsRow("翅膀方向") {
                        SettingsSegmented(selection: $prefs.wingDirection, options: [(.leftOnly, "仅向左"), (.symmetric, "两侧对称")])
                    }
                    SettingsRow("空闲时常驻") {
                        Picker("", selection: $prefs.collapsedAccessory) {
                            ForEach(CollapsedAccessory.allCases) { item in
                                Text(item.title).tag(item)
                            }
                        }
                        .labelsHidden()
                        .fixedSize()
                    }
                    if prefs.collapsedAccessory == .pet {
                        SettingsDivider()
                        HStack(spacing: 14) {
                            PetView(pet: model.pet, height: 30)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 6)
                                .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.black))
                            VStack(alignment: .leading, spacing: 3) {
                                PetStateLabel(pet: model.pet)
                                SettingsHint("听歌时跟着唱，专注时眯眼，电量低或该喝水时担心，3 分钟不操作犯困、10 分钟睡着；喝水、完成番茄会开心一下。")
                            }
                        }
                        SettingToggle("听歌时由岛仔来唱", detail: "关闭后听歌时照常显示封面和律动条", isOn: $prefs.petSingsAlong)
                    }
                }
                SettingsDivider()
                SettingsRow("单行歌词") {
                    SettingsSegmented(selection: $prefs.collapsedLyricsPlacement, options: [(.menuBarLeft, "菜单栏左侧"), (.belowNotch, "刘海下方"), (.hidden, "不显示")])
                }
                NotchDiagram(leftOnly: prefs.wingDirection == .leftOnly, lyricInBar: prefs.collapsedLyricsPlacement == .menuBarLeft,
                             lyricBelow: prefs.collapsedLyricsPlacement == .belowNotch)
                SettingsHint("刘海右边是系统状态栏图标，左边是应用菜单。「仅向左」和「菜单栏左侧」只占刘海左边一小段：不挡状态栏图标，也不会垂到下面挡住应用窗口。")
            }
        }
    }
}

struct PetStateLabel: View {
    @ObservedObject var pet: PetModel

    var body: some View {
        Text("岛仔现在：" + pet.state.title)
            .font(.system(size: 12.5, weight: .medium))
            .foregroundStyle(SettingsPalette.primary)
    }
}

/// 示意图：菜单栏、刘海，以及翅膀和歌词会落在哪里。
struct NotchDiagram: View {
    let leftOnly: Bool
    let lyricInBar: Bool
    let lyricBelow: Bool

    var body: some View {
        GeometryReader { proxy in
            let w = proxy.size.width
            let notchW: CGFloat = 70
            let mid = w / 2
            ZStack(alignment: .topLeading) {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(LinearGradient(colors: [Color(hex: 0x3B4B7A), Color(hex: 0x6B4E7A)], startPoint: .top, endPoint: .bottom))
                // 菜单栏
                Rectangle().fill(Color.white.opacity(0.16)).frame(width: w, height: 18)
                HStack(spacing: 8) {
                    Image(systemName: "apple.logo").font(.system(size: 9))
                    Text("访达  文件  编辑").font(.system(size: 9))
                }
                .foregroundStyle(.white.opacity(0.75))
                .offset(x: 10, y: 3)
                HStack(spacing: 7) {
                    Image(systemName: "wifi")
                    Image(systemName: "battery.75percent")
                    Text("10:24")
                }
                .font(.system(size: 9))
                .foregroundStyle(.white.opacity(0.75))
                .offset(x: w - 88, y: 3)
                // 岛体
                let left: CGFloat = lyricInBar ? 120 : 34
                let right: CGFloat = leftOnly ? 0 : 34
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(Color.black)
                    .frame(width: notchW + left + right, height: lyricBelow ? 34 : 18)
                    .offset(x: mid - notchW / 2 - left)
                    .animation(.spring(response: 0.35, dampingFraction: 0.8), value: left + right)
                // 翅膀里的内容
                HStack(spacing: 5) {
                    RoundedRectangle(cornerRadius: 2).fill(Color(hex: 0xFA3E72)).frame(width: 10, height: 10)
                    if lyricInBar {
                        Text("♪ 这一句歌词").font(.system(size: 8.5, weight: .semibold)).foregroundStyle(.white.opacity(0.9))
                    }
                }
                .offset(x: mid - notchW / 2 - left + 7, y: 4)
                if lyricBelow {
                    Text("♪ 这一句歌词").font(.system(size: 8.5, weight: .semibold)).foregroundStyle(.white.opacity(0.9))
                        .frame(width: notchW + left + right)
                        .offset(x: mid - notchW / 2 - left, y: 20)
                    Text("会挡住下面的窗口").font(.system(size: 9)).foregroundStyle(.orange)
                        .offset(x: mid - 40, y: 42)
                }
                if !leftOnly {
                    Capsule().fill(Color.white.opacity(0.8)).frame(width: 12, height: 6)
                        .offset(x: mid + notchW / 2 + 12, y: 6)
                }
            }
        }
        .frame(height: 62)
    }
}

// MARK: - 页面管理

struct PagesSettings: View {
    @ObservedObject var prefs: Preferences

    var body: some View {
        let ordered = prefs.orderedPages
        let enabledCount = prefs.enabledPages.count
        SettingsStack {
            SettingsSection("展开后的页面") {
                ForEach(ordered) { page in
                    let index = ordered.firstIndex(of: page) ?? 0
                    let isOn = prefs.isPageEnabled(page)
                    if index > 0 { SettingsDivider() }
                    HStack(spacing: 10) {
                        SettingsIconTile(symbol: page.symbol, color: page.settingsColor, size: 24)
                            .opacity(isOn ? 1 : 0.4)
                        Text(page.title)
                            .font(.system(size: 13))
                            .foregroundStyle(SettingsPalette.primary.opacity(isOn ? 1 : 0.5))
                        Spacer()
                        Button {
                            withAnimation(.spring(response: 0.3, dampingFraction: 0.82)) { prefs.movePage(page, offset: -1) }
                        } label: {
                            Image(systemName: "chevron.up").frame(width: 20, height: 20)
                        }
                        .buttonStyle(.borderless)
                        .disabled(index == 0)
                        Button {
                            withAnimation(.spring(response: 0.3, dampingFraction: 0.82)) { prefs.movePage(page, offset: 1) }
                        } label: {
                            Image(systemName: "chevron.down").frame(width: 20, height: 20)
                        }
                        .buttonStyle(.borderless)
                        .disabled(index == ordered.count - 1)
                        SettingsSwitch(isOn: Binding(
                            get: { isOn },
                            set: { prefs.setPage(page, enabled: $0) }
                        ), enabled: !(isOn && enabledCount <= 1))
                    }
                }
            }
            HStack {
                SettingsHint("顺序就是岛上切换条的顺序。隐藏页面只是不在岛上显示，提醒和后台刷新照常工作；至少要保留一个页面。")
                Button("恢复默认") {
                    withAnimation(.spring(response: 0.3, dampingFraction: 0.82)) { prefs.resetPages() }
                }
                .fixedSize()
            }
            .padding(.top, 4)
        }
    }
}

// MARK: - 音乐

struct MusicSettings: View {
    @ObservedObject var prefs: Preferences
    @ObservedObject var player: NowPlayingService
    let model: IslandModel

    var body: some View {
        SettingsStack {
            SettingsFeatureHeader(tab: .music, prefs: prefs, model: model)

            SettingsSection("岛上显示") {
                SettingToggle("播放时伸出封面与律动", detail: prefs.showCollapsedWings ? nil : "需要先在「位置 → 收起时」允许伸出翅膀", isOn: $prefs.showMusicWings)
                SettingsDivider()
                SettingToggle("切歌时弹出提示", detail: "刘海下方弹出一行歌名和歌手", isOn: $prefs.peekOnTrackChange)
                SettingsDivider()
                SettingsRow("单行歌词") {
                    SettingsSegmented(selection: $prefs.collapsedLyricsPlacement, options: [(.menuBarLeft, "菜单栏左侧"), (.belowNotch, "刘海下方"), (.hidden, "不显示")])
                }
                SettingsDivider()
                SettingToggle("音乐页显示音量调节", detail: "「音乐」和 Spotify 调播放器自己的音量；其他播放器调系统音量（macOS 不能单独调其他应用的音量）", isOn: $prefs.musicVolumeControl)
            }

            SettingsSection("播放信息") {
                SettingsRow("来源") {
                    Text(player.sourceSummary)
                        .font(.system(size: 12))
                        .foregroundStyle(player.adapterUsable ? SettingsPalette.secondary : SettingsPalette.warning)
                        .fixedSize(horizontal: false, vertical: true)
                }
                SettingsHint("网易云、QQ 音乐、Spotify、「音乐」和浏览器里的播放都能读到。歌词依次从网易云、QQ 音乐、LRCLIB 查找，同步歌词会缓存在本机。")
            }
        }
    }
}

// MARK: - 消息提醒

struct MessageSettings: View {
    @ObservedObject var prefs: Preferences
    @ObservedObject var unread: UnreadMonitor
    let model: IslandModel

    var body: some View {
        SettingsStack {
            SettingsFeatureHeader(tab: .messages, prefs: prefs, model: model)

            SettingsSection("未读提醒") {
                SettingToggle("读取 Dock 图标上的红点", detail: "只读红点上的数字，不读取聊天内容", isOn: $prefs.unreadEnabled)
                if prefs.unreadEnabled {
                    SettingsRow("状态") {
                        HStack {
                            Text(statusLabel)
                                .font(.system(size: 12))
                                .foregroundStyle(unread.status == .running ? SettingsPalette.secondary : SettingsPalette.warning)
                            if unread.status == .needsPermission {
                                Button("去授权") {
                                    unread.requestPermission()
                                    DockBadgeReader.openPrivacySettings()
                                }
                            }
                        }
                    }
                }
                SettingsDivider()
                SettingToggle("来新消息时弹出提示", detail: "同一个应用 20 秒内只提示一次", isOn: $prefs.peekOnUnread, enabled: prefs.unreadEnabled)
                SettingsDivider()
                SettingToggle("收起时显示未读图标和数字", isOn: $prefs.showUnreadWings, enabled: prefs.unreadEnabled)
                SettingsHint("需要在「系统设置 → 隐私与安全性 → 辅助功能」里允许岛仔（用 make run 运行时是允许「终端」）。点小岛上的未读图标会打开对应的应用。")
            }

            SettingsSection("留意哪些应用") {
                FlowChips(items: MessengerApp.allCases.map { ($0.rawValue, $0.name) }, selected: Set(prefs.unreadApps)) { key in
                    var next = prefs.unreadApps.filter { $0 != key }
                    if !prefs.unreadApps.contains(key) { next.append(key) }
                    prefs.unreadApps = next
                }
                SettingsDivider()
                SettingToggle("其他应用", detail: "邮件、Telegram、Slack…… Dock 上有红点就显示", isOn: $prefs.unreadOtherApps)
                SettingsHint("应用要在 Dock 里显示图标才读得到。如果某个应用关掉了「通知 → 标记」，它的图标上不会出现红点，可以在「系统设置 → 通知」里为它打开。")
            }
        }
    }

    private var statusLabel: String {
        switch unread.status {
        case .running: return unread.items.isEmpty ? "正在读取，没有未读" : "正在读取，\(unread.items.count) 个应用有未读"
        case .needsPermission: return "需要辅助功能权限"
        case .dockUnavailable: return "暂时读不到 Dock"
        case .off: return "启动中…"
        }
    }
}

/// 一排可点选的标签，放不下时自动换行。
struct FlowChips: View {
    let items: [(String, String)]
    let selected: Set<String>
    let toggle: (String) -> Void

    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 92), spacing: 8, alignment: .leading)], alignment: .leading, spacing: 8) {
            ForEach(items.indices, id: \.self) { index in
                let item = items[index]
                SettingsChip(title: item.1, on: selected.contains(item.0)) { toggle(item.0) }
            }
        }
    }
}

// MARK: - 日程

struct AgendaSettings: View {
    @ObservedObject var prefs: Preferences
    @ObservedObject var calendar: CalendarService
    let model: IslandModel

    var body: some View {
        SettingsStack {
            SettingsFeatureHeader(tab: .agenda, prefs: prefs, model: model)

            SettingsSection("日历") {
                SettingsRow("读取权限") {
                    HStack {
                        Text(accessLabel)
                            .font(.system(size: 12))
                            .foregroundStyle(calendar.access == .granted ? SettingsPalette.secondary : SettingsPalette.warning)
                        if calendar.access != .granted {
                            Button(calendar.access == .notDetermined ? "允许访问" : "打开系统设置") {
                                calendar.requestAccess()
                            }
                        }
                    }
                }
                SettingsHint("日程来自系统「日历」。在「系统设置 → 互联网账户」里添加 iCloud、Google、Exchange、CalDAV 等账户后会自动同步过来，岛仔不保存日历账号密码。")
            }

            SettingsSection("新建日程") {
                let calendars = calendar.writableCalendars
                SettingsRow("存到") {
                    Picker("", selection: $calendar.defaultCalendarID) {
                        Text("系统默认日历").tag("")
                        ForEach(calendars.indices, id: \.self) { index in
                            Text(calendars[index].title).tag(calendars[index].id)
                        }
                    }
                    .labelsHidden()
                    .fixedSize()
                }
                SettingsRow("默认提醒") {
                    Picker("", selection: $calendar.defaultAlarm) {
                        ForEach(EventEditor.alarmChoices.indices, id: \.self) { index in
                            Text(EventEditor.alarmChoices[index].1).tag(EventEditor.alarmChoices[index].0)
                        }
                    }
                    .labelsHidden()
                    .fixedSize()
                }
                SettingsHint("在岛上的「日程」页点「新建」，或点一条日程修改。新建的日程存进系统「日历」，iCloud、Google 等账户会同步到其他设备。重复日程、只读日历（订阅的节假日等）请在「日历」里修改。")
            }

            SettingsSection("提醒") {
                SettingToggle("日程开始前在小岛上提醒", isOn: $prefs.calendarReminders)
                SettingsRow("提前") {
                    SettingsSegmented(selection: $prefs.reminderLeadMinutes, options: [1, 3, 5, 10, 15, 30].map { ($0, "\($0) 分钟") }, minItemWidth: 52)
                        .disabled(!prefs.calendarReminders)
                        .opacity(prefs.calendarReminders ? 1 : 0.5)
                }
                SettingsHint("日程里有腾讯会议、飞书、钉钉、Zoom、Teams、Google Meet 链接时，点提醒即可加入会议。")
            }
        }
    }

    private var accessLabel: String {
        switch calendar.access {
        case .granted: return "已允许"
        case .notDetermined: return "尚未授权"
        case .denied: return "已拒绝"
        case .writeOnly: return "只有写入权限，无法读取"
        }
    }
}

// MARK: - 验证码

struct CodeSettings: View {
    @ObservedObject var prefs: Preferences
    @ObservedObject var codes: CodeCenter
    @ObservedObject var mail: MailService
    @ObservedObject var navigation: SettingsNavigation
    let model: IslandModel

    var body: some View {
        SettingsStack {
            SettingsFeatureHeader(tab: .codes, prefs: prefs, model: model)

            SettingsSection("验证码") {
                SettingToggle("收到验证码时自动复制", detail: "新验证码在刘海处弹出 15 秒，点按复制。复制时标记为「敏感内容」，剪贴板管理工具一般不会记录。", isOn: $prefs.autoCopyCodes)
            }

            SettingsSection("短信（「信息」）") {
                SettingToggle("读取「信息」里的短信验证码", detail: "只在本机读取，不上传", isOn: $prefs.readMessages)
                if prefs.readMessages {
                    SettingsRow("状态") {
                        HStack {
                            Text(messagesLabel)
                                .font(.system(size: 12))
                                .foregroundStyle(codes.messagesStatus == .running ? SettingsPalette.secondary : SettingsPalette.warning)
                            if codes.messagesStatus == .needsAccess {
                                Button("打开系统设置") { MessagesWatcher.openPrivacySettings() }
                            }
                        }
                    }
                }
                SettingsHint("需要 iPhone 在「设置 → 信息 → 短信转发」里打开这台 Mac；还需要在「系统设置 → 隐私与安全性 → 完全磁盘访问权限」里允许岛仔（用 make run 运行时是允许「终端」）。")
            }

            SettingsSection("邮件里的验证码") {
                SettingsRow("邮箱") {
                    HStack {
                        let enabled = mail.accounts.filter { $0.enabled }
                        Text(mail.accounts.isEmpty ? "还没有添加邮箱" : "\(enabled.count) 个邮箱在收信")
                            .font(.system(size: 12.5))
                            .foregroundStyle(SettingsPalette.secondary)
                        Spacer()
                        Button(mail.accounts.isEmpty ? "添加邮箱…" : "管理邮箱…") { navigation.tab = .mail }
                    }
                }
                SettingsHint("邮箱在「邮箱」页添加。收到的邮件里有验证码时，会在刘海处弹出，岛上的「邮件」页也能直接复制。")
            }
        }
    }

    private var messagesLabel: String {
        switch codes.messagesStatus {
        case .running: return "正在读取"
        case .needsAccess: return "需要完全磁盘访问权限"
        case .failed(let reason): return reason
        case .off: return "启动中…"
        }
    }
}

/// 「邮箱」设置页：添加邮箱、新邮件提醒。
struct MailSettings: View {
    @ObservedObject var prefs: Preferences
    @ObservedObject var mail: MailService
    @ObservedObject var form: MailAccountForm
    let model: IslandModel

    var body: some View {
        SettingsStack {
            SettingsFeatureHeader(tab: .mail, prefs: prefs, model: model)

            SettingsSection("邮箱") {
                if mail.accounts.isEmpty && !form.isPresented {
                    SettingsHint("还没有添加邮箱。支持 QQ、163、126、腾讯企业邮、iCloud、Gmail 和自定义 IMAP。")
                }
                ForEach(mail.accounts) { account in
                    if account.id != mail.accounts.first?.id { SettingsDivider() }
                    MailAccountRow(account: account, status: mail.statuses[account.id] ?? .off, mail: mail)
                }
                if form.isPresented {
                    if !mail.accounts.isEmpty { SettingsDivider() }
                    MailAccountFormView(form: form)
                        .transition(.opacity.combined(with: .move(edge: .top)))
                } else {
                    Button("添加邮箱…") {
                        withAnimation(.spring(response: 0.3, dampingFraction: 0.85)) { form.present() }
                    }
                }
            }

            SettingsSection("新邮件") {
                SettingToggle("新邮件在刘海处提示", detail: "显示发件人和主题，点一下打开「邮件」页", isOn: $prefs.peekOnNewMail)
                SettingsDivider()
                SettingToggle("只提示带验证码的邮件", detail: "普通邮件照常收取，可以在「邮件」页查看", isOn: $prefs.mailCodeOnly, enabled: prefs.peekOnNewMail)
                SettingsHint("岛仔只读打开收件箱，不会把邮件标为已读、也不会移动或删除邮件。在岛仔里看过的邮件只在本机标为已读。正文只在内存里，不写入磁盘。")
            }
        }
    }
}

struct MailAccountRow: View {
    let account: MailAccount
    let status: MailStatus
    let mail: MailService

    var body: some View {
        HStack(alignment: .center, spacing: 10) {
            SettingsIconTile(symbol: "envelope.fill", color: Color(hex: 0x14A3A3), size: 26)
            VStack(alignment: .leading, spacing: 2) {
                Text(account.email)
                    .font(.system(size: 13))
                    .foregroundStyle(SettingsPalette.primary)
                Text("\(account.provider.label) · \(account.enabled ? status.label : "已暂停")")
                    .font(.system(size: 11.5))
                    .foregroundStyle(status.isProblem && account.enabled ? SettingsPalette.warning : SettingsPalette.secondary)
                    .lineLimit(2)
            }
            Spacer()
            SettingsSwitch(isOn: Binding(
                get: { account.enabled },
                set: { mail.setEnabled($0, for: account) }
            ))
            Button(role: .destructive) {
                mail.remove(account)
            } label: {
                Image(systemName: "trash")
            }
            .buttonStyle(.borderless)
            .help("删除这个邮箱（同时删除钥匙串里的授权码）")
        }
    }
}

/// 添加邮箱的表单状态。
@MainActor
final class MailAccountForm: ObservableObject {
    @Published var isPresented = false
    @Published var provider: MailProvider = .qq
    @Published var email = "" {
        didSet {
            // 按邮箱后缀自动选类型，用户手动选过就不再改。
            if !providerTouched, let guessed = MailProvider.guess(email: email), guessed != provider {
                provider = guessed
                providerTouched = false
            }
        }
    }
    @Published var password = ""
    @Published var host = ""
    @Published var port = "993"
    @Published var username = ""
    @Published private(set) var testing = false
    @Published private(set) var error: String?

    private var providerTouched = false
    private weak var mail: MailService?

    init(mail: MailService) {
        self.mail = mail
    }

    var providerBinding: Binding<MailProvider> {
        Binding(get: { self.provider }, set: { self.provider = $0; self.providerTouched = true })
    }

    func present() {
        isPresented = true
        error = nil
    }

    func cancel() {
        isPresented = false
        reset()
    }

    func submit() {
        guard let mail, !testing else { return }
        let account = MailAccount(
            email: email,
            provider: provider,
            host: host,
            port: UInt16(port.trimmingCharacters(in: .whitespaces)) ?? 0,
            username: username
        )
        if let problem = account.validate() {
            error = problem
            return
        }
        testing = true
        error = nil
        let secret = password
        Task {
            do {
                try await mail.add(account, password: secret)
                testing = false
                isPresented = false
                reset()
            } catch let failure as IMAPError {
                testing = false
                error = failure.message
            } catch {
                testing = false
                self.error = error.localizedDescription
            }
        }
    }

    private func reset() {
        provider = .qq
        providerTouched = false
        email = ""
        password = ""
        host = ""
        port = "993"
        username = ""
        error = nil
    }
}

struct MailAccountFormView: View {
    @ObservedObject var form: MailAccountForm

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            SettingsRow("邮箱类型") {
                Picker("", selection: form.providerBinding) {
                    ForEach(MailProvider.allCases) { provider in
                        Text(provider.label).tag(provider)
                    }
                }
                .labelsHidden()
                .fixedSize()
            }
            SettingsRow("邮箱地址") {
                TextField("", text: $form.email, prompt: Text("name@example.com"))
                    .textFieldStyle(.roundedBorder)
            }
            if form.provider == .custom {
                SettingsRow("IMAP 服务器") {
                    TextField("", text: $form.host, prompt: Text("imap.example.com"))
                        .textFieldStyle(.roundedBorder)
                }
                SettingsRow("端口") {
                    TextField("", text: $form.port, prompt: Text("993"))
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 90)
                }
                SettingsRow("用户名") {
                    TextField("", text: $form.username, prompt: Text("留空则使用邮箱地址"))
                        .textFieldStyle(.roundedBorder)
                }
            }
            SettingsRow("授权码") {
                SecureField("", text: $form.password, prompt: Text("授权码 / 应用专用密码，不是登录密码"))
                    .textFieldStyle(.roundedBorder)
            }

            SettingsHint(form.provider.hint)
            if let link = form.provider.setupLink, let url = URL(string: link.url) {
                Link(link.title, destination: url)
                    .font(.system(size: 11.5))
            }
            if let error = form.error {
                SettingsHint(error, color: .red)
            }
            HStack {
                SettingsHint("授权码只保存在本机钥匙串里，只读打开收件箱，不会把邮件标为已读。")
                Button("取消") {
                    withAnimation(.spring(response: 0.3, dampingFraction: 0.85)) { form.cancel() }
                }
                .fixedSize()
                Button(form.testing ? "正在连接…" : "连接并保存") { form.submit() }
                    .buttonStyle(SettingsButtonStyle(prominent: true))
                    .keyboardShortcut(.defaultAction)
                    .disabled(form.testing || !form.provider.supported)
                    .fixedSize()
            }
        }
    }
}

// MARK: - 天气

struct WeatherSettings: View {
    @ObservedObject var weather: WeatherService
    @ObservedObject var search: WeatherCitySearch
    @ObservedObject var prefs: Preferences
    let model: IslandModel
    @ObservedObject var form: QWeatherForm

    var body: some View {
        SettingsStack {
            SettingsFeatureHeader(tab: .weather, prefs: prefs, model: model)

            SettingsSection("地点") {
                SettingsSegmented(selection: Binding(
                    get: { weather.automatic },
                    set: { automatic in
                        if automatic { weather.useAutomaticLocation() }
                    }
                ), options: [(true, "按网络自动定位"), (false, weather.place.map { "指定城市：\($0.label)" } ?? "指定城市")])

                if let snapshot = weather.snapshot {
                    SettingsRow("当前") {
                        Text("\(snapshot.place) · \(WeatherPage.degrees(snapshot.temp)) \(snapshot.description)")
                            .font(.system(size: 12.5))
                            .foregroundStyle(SettingsPalette.primary)
                    }
                }
                if let error = weather.error {
                    SettingsHint(error, color: SettingsPalette.warning)
                }
                HStack {
                    SettingsHint("自动定位按网络出口估算城市，开了代理或 VPN 时可能不准，这时请在下面指定城市。")
                    Button(weather.loading ? "正在刷新…" : "立即刷新") { weather.refreshManually() }
                        .disabled(!weather.canRefreshManually)
                        .fixedSize()
                }
            }

            SettingsSection("指定城市") {
                TextField("", text: $search.query, prompt: Text("搜索城市，例如：杭州、佛山、London"))
                    .textFieldStyle(.roundedBorder)
                if search.searching {
                    HStack(spacing: 6) {
                        ProgressView().controlSize(.small)
                        SettingsHint("正在搜索…")
                    }
                } else if let error = search.error {
                    SettingsHint(error, color: SettingsPalette.warning)
                }
                ForEach(Array(search.results.prefix(8))) { place in
                    if place.id != search.results.first?.id { SettingsDivider() }
                    Button {
                        weather.use(place)
                        search.clear()
                    } label: {
                        HStack {
                            VStack(alignment: .leading, spacing: 1) {
                                Text(place.label)
                                    .font(.system(size: 13))
                                    .foregroundStyle(SettingsPalette.primary)
                                if !place.region.isEmpty {
                                    Text(place.region)
                                        .font(.system(size: 11.5))
                                        .foregroundStyle(SettingsPalette.secondary)
                                }
                            }
                            Spacer()
                            if weather.place?.id == place.id {
                                Image(systemName: "checkmark").foregroundStyle(SettingsPalette.green)
                            }
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
                SettingsHint("同名地点很多时（比如「佛山」也是云南的一个乡镇），请看第二行的省份确认。")
            }

            SettingsSection("数据来源") {
                SettingsSegmented(selection: Binding(
                    get: { weather.provider },
                    set: { next in
                        if next == .qweather && !weather.qweatherConfigured {
                            form.expanded = true
                        } else {
                            weather.setProvider(next)
                        }
                    }
                ), options: [(.openMeteo, "Open-Meteo（免费）"), (.qweather, "和风天气")])

                if weather.provider == .openMeteo {
                    Link("天气数据由 Open-Meteo.com 提供（CC BY 4.0）", destination: WeatherProvider.openMeteo.url)
                        .font(.system(size: 12.5))
                    SettingsHint("每 15 分钟刷新一次，失败时逐步延长间隔；离线时显示上一次的结果。")
                } else {
                    Link("天气数据由和风天气提供", destination: WeatherProvider.qweather.url)
                        .font(.system(size: 12.5))
                    SettingsHint("每小时刷新一次（每次 2 个请求）。凭据被拒或请求过多时暂停自动刷新，等你手动刷新。")
                }
            }

            SettingsSection("和风天气") {
                SettingsRow("状态") {
                    Text(weather.qweatherConfigured ? "已配置：\(weather.qweatherHost)" : "未配置")
                        .font(.system(size: 12))
                        .foregroundStyle(SettingsPalette.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                SettingsDivider()
                SettingsRow("本月请求") {
                    Text("\(weather.qweatherUsage) / \(QWeather.limit)")
                        .font(.system(size: 12))
                        .monospacedDigit()
                        .foregroundStyle(weather.qweatherUsage >= QWeather.limit ? SettingsPalette.warning : SettingsPalette.secondary)
                }
                if form.expanded || !weather.qweatherConfigured {
                    SettingsDivider()
                    TextField("", text: $form.host, prompt: Text("API Host，例如 abc1234xyz.re.qweatherapi.com"))
                        .textFieldStyle(.roundedBorder)
                    SecureField("", text: $form.key, prompt: Text(weather.qweatherConfigured ? "API Key（留空表示不改）" : "API Key"))
                        .textFieldStyle(.roundedBorder)
                    if let message = form.message {
                        SettingsHint(message, color: form.failed ? SettingsPalette.warning : SettingsPalette.green)
                    }
                    HStack {
                        Link("打开和风天气控制台", destination: URL(string: "https://console.qweather.com/")!)
                            .font(.system(size: 12))
                        Spacer()
                        if weather.qweatherConfigured {
                            Button("取消") { form.reset(); form.expanded = false }
                        }
                        Button(form.testing ? "正在测试…" : "测试并保存") {
                            form.testing = true
                            form.message = nil
                            let host = form.host, key = form.key
                            Task {
                                let failure = await weather.configureQWeather(host: host, key: key)
                                form.testing = false
                                form.failed = failure != nil
                                form.message = failure ?? "已保存，正在使用和风天气"
                                if failure == nil { form.key = ""; form.expanded = false }
                            }
                        }
                        .disabled(form.testing)
                    }
                } else {
                    SettingsDivider()
                    HStack {
                        if let message = form.message {
                            SettingsHint(message, color: form.failed ? SettingsPalette.warning : SettingsPalette.green)
                        }
                        Spacer()
                        Button("修改凭据") {
                            form.host = weather.qweatherHost
                            form.message = nil
                            form.expanded = true
                        }
                        Button("删除") { weather.removeQWeather(); form.reset() }
                    }
                }
                SettingsHint("在控制台创建项目和凭据（API KEY），把「设置 → API Host」里的专属域名和 Key 填在这里。项目需要开通「实时天气」和「每日天气预报」。Key 保存在钥匙串里；为防止超额，本机每月最多发 5,000 次请求。")
            }
        }
        .onAppear { if form.host.isEmpty { form.host = weather.qweatherHost } }
    }
}

/// 和风天气凭据表单（不用 SwiftUI 状态宏，放在 ObservableObject 里）。
@MainActor
final class QWeatherForm: ObservableObject {
    @Published var host = ""
    @Published var key = ""
    @Published var expanded = false
    @Published var testing = false
    @Published var message: String?
    @Published var failed = false

    func reset() {
        host = ""
        key = ""
        message = nil
        failed = false
        testing = false
    }
}

// MARK: - 系统性能

struct PerformanceSettings: View {
    @ObservedObject var prefs: Preferences
    let model: IslandModel

    var body: some View {
        SettingsStack {
            SettingsFeatureHeader(tab: .performance, prefs: prefs, model: model)

            SettingsSection("岛上常驻") {
                SettingToggle("收起时显示实时网速", detail: prefs.showCollapsedWings ? "放歌或有未读时优先显示它们；只往左长，不挡右边的状态栏图标" : "需要先在「位置 → 收起时」允许伸出翅膀",
                              isOn: Binding(
                                get: { prefs.collapsedAccessory == .network },
                                set: { prefs.collapsedAccessory = $0 ? .network : .none }
                              ))
            }

            SettingsSection("说明") {
                SettingsHint("CPU（含每个核心）、内存（和「活动监视器」同一口径，附内存压力）、网络、磁盘，每项带最近一分钟的折线，并列出最占 CPU 的应用。只在「性能」页打开、或打开了常驻网速时每秒采样，平时不占资源，也不需要任何权限。")
                SettingsHint("暂不显示 GPU 占用和温度：Apple 芯片上这两项只能通过需要管理员权限的 powermetrics 读取。")
            }
        }
    }
}

// MARK: - 无线设备

struct DeviceSettings: View {
    @ObservedObject var prefs: Preferences
    @ObservedObject var bluetooth: BluetoothService
    let model: IslandModel

    var body: some View {
        SettingsStack {
            SettingsFeatureHeader(tab: .devices, prefs: prefs, model: model)

            SettingsSection("提示") {
                SettingToggle("设备连上时提示", detail: "带上当前电量", isOn: $prefs.peekOnBluetoothConnect)
                SettingsDivider()
                SettingToggle("设备断开时提示", isOn: $prefs.peekOnBluetoothDisconnect)
                SettingsDivider()
                SettingsRow("电量低提醒") {
                    SettingsSegmented(selection: $prefs.bluetoothLowBattery, options: [(0, "不提醒"), (10, "10%"), (15, "15%"), (20, "20%"), (30, "30%")], minItemWidth: 48)
                }
                SettingsHint("电量来自系统蓝牙（和「控制中心」里看到的一样）。AirPods、Beats、妙控键盘鼠标，以及大多数通过免提协议报告电量的耳机都能显示；没有报告电量的设备只显示已连接。")
            }

            SettingsSection("当前已连接") {
                if bluetooth.connected.isEmpty {
                    SettingsHint(bluetooth.ready ? "没有已连接的设备" : "正在读取…")
                }
                ForEach(bluetooth.connected) { device in
                    if device.id != bluetooth.connected.first?.id { SettingsDivider() }
                    HStack(spacing: 10) {
                        SettingsIconTile(symbol: device.kind.symbol, color: Color(hex: 0x2F7DF6), size: 26)
                        Text(device.name)
                            .font(.system(size: 13))
                            .foregroundStyle(SettingsPalette.primary)
                        Spacer()
                        Text(device.batterySummary ?? "没有报告电量")
                            .font(.system(size: 12))
                            .monospacedDigit()
                            .foregroundStyle(SettingsPalette.secondary)
                    }
                }
            }
        }
    }
}

// MARK: - 关于

struct AboutSettings: View {
    @ObservedObject var updater: Updater

    var body: some View {
        SettingsStack {
            SettingsCard {
                HStack(spacing: 14) {
                    Image(nsImage: NSApp.applicationIconImage)
                        .resizable()
                        .frame(width: 60, height: 60)
                    VStack(alignment: .leading, spacing: 3) {
                        Text("岛仔 · macOS 版")
                            .font(.system(size: 17, weight: .bold))
                            .foregroundStyle(SettingsPalette.primary)
                        Text("一座小岛，装下桌面日常。")
                            .font(.system(size: 12))
                            .foregroundStyle(SettingsPalette.secondary)
                        Text("版本 \(AppInfo.version) · 逻辑核心：\(DaozaiCore.backendDescription)")
                            .font(.system(size: 11.5))
                            .foregroundStyle(SettingsPalette.hint)
                    }
                    Spacer()
                }
            }

            SettingsSection("更新") {
                SettingsRow("GitHub 仓库") {
                    TextField("", text: $updater.repo, prompt: Text("yourname/daozai-mac"))
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 230)
                }
                SettingsDivider()
                SettingToggle("自动检查更新", detail: "每天最多检查一次，发现新版本时在小岛上提示", isOn: $updater.autoCheck)
                SettingsDivider()
                updateStatus
                SettingsHint("从这个仓库的 GitHub Releases 下载 zip（用 make release 生成）。安装前会核对 Bundle ID、版本号，以及签名证书和当前岛仔是否同一张，任何一项不对都不会安装。")
            }

            SettingsSection("开源") {
                if let url = URL(string: "https://github.com/Renly1994/xiaotang-daozai") {
                    Link("基于岛仔 Windows 版（MIT 许可）", destination: url).font(.system(size: 12.5))
                }
                if let url = URL(string: "https://github.com/ungive/mediaremote-adapter") {
                    Link("播放信息读取：mediaremote-adapter（BSD 3-Clause 许可）", destination: url).font(.system(size: 12.5))
                }
                if let url = URL(string: "https://open-meteo.com/") {
                    Link("天气数据：Open-Meteo（CC BY 4.0）", destination: url).font(.system(size: 12.5))
                }
                SettingsHint("设置窗口的版式和配色取自岛仔的设置界面。")
            }
        }
    }

    @ViewBuilder
    private var updateStatus: some View {
        switch updater.status {
        case .available(let release):
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("新版本 \(release.version)（当前 \(updater.currentVersion)）")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(SettingsPalette.green)
                    Spacer()
                    Button("稍后") { updater.skip(release) }
                    Button("查看发布页") { NSWorkspace.shared.open(release.page) }
                    Button(release.asset == nil ? "去下载" : "下载并安装") { updater.install(release) }
                        .keyboardShortcut(.defaultAction)
                }
                if !release.notes.isEmpty {
                    ScrollView {
                        Text(release.notes)
                            .font(.system(size: 11.5))
                            .foregroundStyle(SettingsPalette.secondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .textSelection(.enabled)
                    }
                    .frame(maxHeight: 120)
                }
                if release.asset == nil {
                    SettingsHint("这个版本没有附带 zip 安装包，只能去发布页手动下载。", color: SettingsPalette.warning)
                } else if !updater.canInstallInPlace {
                    SettingsHint("现在是用 make run 运行的，不能自动替换；请用 make install 安装后的岛仔更新。", color: SettingsPalette.warning)
                }
            }
        default:
            HStack {
                Text(statusText)
                    .font(.system(size: 12))
                    .foregroundStyle(statusIsError ? SettingsPalette.warning : SettingsPalette.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer()
                Button(updater.status == .checking ? "正在检查…" : "检查更新") { updater.check() }
                    .disabled(updater.status == .checking || updater.status == .downloading || updater.status == .installing || !updater.repoValid)
            }
        }
    }

    private var statusIsError: Bool {
        if case .failed = updater.status { return true }
        return false
    }

    private var statusText: String {
        switch updater.status {
        case .idle:
            if let last = updater.lastChecked {
                return "当前版本 \(updater.currentVersion) · 上次检查 " + CodeRow.relative(last, now: Date())
            }
            return "当前版本 \(updater.currentVersion)"
        case .checking: return "正在检查 GitHub…"
        case .upToDate: return "已经是最新版本（\(updater.currentVersion)）"
        case .downloading: return "正在下载新版本…"
        case .installing: return "校验通过，岛仔马上会重新打开…"
        case .failed(let message): return message
        case .available: return ""
        }
    }
}
