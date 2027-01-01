import AppKit
import Combine
import SwiftUI

enum IslandPage: String, CaseIterable, Identifiable {
    case music
    case messages
    case agenda
    case todo
    case focus
    case health
    case shelf
    case mail
    case codes
    case weather
    case devices
    case performance
    case quota
    case timeline
    case today

    var id: String { rawValue }

    var symbol: String {
        switch self {
        case .music: return "music.note"
        case .messages: return "bubble.left.and.bubble.right.fill"
        case .agenda: return "calendar"
        case .todo: return "checklist"
        case .focus: return "timer"
        case .health: return "drop.fill"
        case .shelf: return "tray.full.fill"
        case .mail: return "envelope.fill"
        case .codes: return "key.fill"
        case .weather: return "cloud.sun.fill"
        case .devices: return "headphones"
        case .performance: return "gauge.with.dots.needle.33percent"
        case .quota: return "chart.pie.fill"
        case .timeline: return "sun.horizon.fill"
        case .today: return "clock.fill"
        }
    }

    var title: String {
        switch self {
        case .music: return "音乐"
        case .messages: return "消息"
        case .agenda: return "日程"
        case .todo: return "待办"
        case .focus: return "专注"
        case .health: return "健康"
        case .shelf: return "置物"
        case .mail: return "邮件"
        case .codes: return "验证码"
        case .weather: return "天气"
        case .devices: return "设备"
        case .performance: return "性能"
        case .quota: return "额度"
        case .timeline: return "时光"
        case .today: return "今日"
        }
    }
}

/// 收起状态下短暂弹出的提示（切歌、接通电源……），类似 iPhone 灵动岛的活动提醒。
struct Peek: Equatable, Identifiable {
    enum Icon: Equatable {
        case artwork
        case symbol(String, Color)
        /// 应用图标（.app 的路径）。
        case app(String)
    }

    /// 点按提示时做什么。没有动作时点按展开小岛。
    enum Action: Equatable {
        case copy(String)
        case open(IslandPage)
        case openURL(URL)
        case openApp(URL)
        /// 喝水提醒：点一下就记一次。
        case drinkWater
        /// 久坐提醒：点一下表示已经起身活动过。
        case standUp
        /// 打开设置窗口的某一页（SettingsNavigation.Tab 的 rawValue）。
        case openSettings(String)
    }

    var id = UUID()
    var icon: Icon
    var title: String
    var subtitle: String?
    var action: Action?
    /// 显示多久（秒）；为空时用默认时长。
    var duration: TimeInterval?
    /// 重要提示（验证码、日程）：前台应用全屏、小岛隐藏时也会弹出。
    var important: Bool = false
    /// 同一类提示（音量、输入法……）连续出现时原地更新，不重新弹一次。
    var key: String? = nil
    /// 进度条（音量等），0–1。
    var progress: Double? = nil
}

/// 收起状态下刘海两侧翅膀的显示内容（由 IslandModel 统一计算，保证尺寸计算与视图完全一致）。
/// 临时内容（常驻组件见 Resident.swift，排在这些后面）。
enum CollapsedWingMode: Hashable {
    case none
    case music
    case unread
    case musicAndUnread
    /// 专注计时中：显示剩余时间。
    case focus
    /// 喝水或久坐提醒待处理。
    case health
}

/// 小岛的状态中心：开合、页面、提示，以及各数据服务。
@MainActor
final class IslandModel: ObservableObject {
    @Published private(set) var geometry: IslandGeometry = .fallback
    @Published private(set) var isOpen = false
    /// 展开后钉住保持展开，鼠标移开或点外部时不自动收起。
    @Published private(set) var isPinnedOpen = false
    /// 正在岛上输入（新建或修改待办）：鼠标移开、点外面都不收起。
    @Published private(set) var isEditing = false

    /// 正在从访达拖文件到岛上。
    @Published private(set) var isDraggingFiles = false

    /// 现在不能自动收起。
    var staysOpen: Bool { isPinnedOpen || isEditing || isDraggingFiles || isMovingIsland }
    private(set) var isMovingIsland = false
    private(set) var openedByUser = false
    var moveIsland: ((Bool) -> Void)?
    @Published var page: IslandPage = .music {
        didSet {
            guard page != oldValue else { return }
            let pages = prefs.enabledPages
            let from = pages.firstIndex(of: oldValue) ?? 0
            let to = pages.firstIndex(of: page) ?? 0
            pageDirection = to >= from ? 1 : -1
            if page == .health { dismissHealthBanner() }
        }
    }
    @Published private(set) var peek: Peek?
    /// 展开态下收到的喝水/久坐提醒横幅。
    @Published var expandedHealthBanner: HealthService.Kind?
    private var healthBannerWork: DispatchWorkItem?
    /// 前台应用正在全屏（不管设置如何，供设置页显示检测结果）。
    @Published private(set) var frontmostFullscreen = false
    /// 因为全屏而隐藏小岛。隐藏时只有带动作的提示（验证码、日程）会出现。
    @Published private(set) var fullscreenHidden = false
    @Published private(set) var windowOverlapsIsland = false
    var showsAvoidanceHandle: Bool { windowOverlapsIsland && !isOpen && peek == nil && !fullscreenHidden }
    /// 指针停在收起的小岛上、还没展开：岛体轻微鼓起，提示「马上展开」。
    @Published private(set) var hovering = false
    /// 展开后内容依次浮现的开关（展开时先置 false，下一帧再动画到 true）。
    @Published private(set) var revealed = false
    /// 上一次切页的方向：1 = 往后，-1 = 往前。用于页面左右滑入。
    @Published private(set) var pageDirection = 1

    let prefs = Preferences()
    let nowPlaying = NowPlayingService()
    let battery = BatteryService()
    let clock = ClockService()
    let lyrics = LyricsService()
    let calendar = CalendarService()
    let mail = MailService()
    let codes = CodeCenter()
    let weather = WeatherService()
    let unread = UnreadMonitor()
    let bluetooth = BluetoothService()
    let performance = PerformanceService()
    let quota = QuotaService()
    let system = SystemStatusMonitor()
    let todos = TodoStore()
    let timeline = TimelineState()
    lazy var mcp = MCPServer(model: self)
    lazy var todoEditor = TodoEditor(store: todos)
    lazy var eventEditor = EventEditor(service: calendar)
    let focus = FocusTimer()
    let health = HealthService()
    let shelf = ShelfStore()
    let clipboard = ClipboardHistory()
    let volume = VolumeControl()
    let pet = PetModel()
    /// 悬浮云皮肤的光晕位置。
    let fluidPointer = FluidPointer()
    let updater = Updater()
    private var dragExitWork: DispatchWorkItem?
    private var lastUnreadPeek: [String: Date] = [:]

    private var pointerInside = false
    /// 上一次排布时常驻组件的指纹（见 Resident.swift）。
    private(set) var residentKey = ""
    private var pointerOverNotch = false
    private var hoverWork: DispatchWorkItem?
    private var leaveWork: DispatchWorkItem?
    private var peekWork: DispatchWorkItem?
    private var cancellables = Set<AnyCancellable>()
    private var startedAt = Date()

    func start() {
        startedAt = Date()
        if !prefs.isPageEnabled(page), let first = prefs.enabledPages.first {
            page = first
        }
        refreshGeometry()
        nowPlaying.start()
        lyrics.start(player: nowPlaying)
        battery.lowBatteryThreshold = { [weak self] in self?.prefs.batteryLowThreshold ?? 20 }
        battery.onLowBattery = { [weak self] level in self?.batteryLow(level) }
        battery.start()
        clock.start()

        calendar.reminderLeadMinutes = { [weak self] in self?.prefs.reminderLeadMinutes ?? 5 }
        calendar.remindersEnabled = { [weak self] in self?.prefs.calendarReminders ?? true }
        calendar.onUpcoming = { [weak self] event, minutes in self?.eventUpcoming(event, minutes: minutes) }
        calendar.start()

        codes.onNewCode = { [weak self] entry in self?.codeArrived(entry) }
        codes.start(mail: mail, prefs: prefs)
        mail.start()
        weather.start()
        unread.onNewMessages = { [weak self] item in self?.messagesArrived(item) }
        unread.start(prefs: prefs)
        bluetooth.lowBatteryThreshold = { [weak self] in self?.prefs.bluetoothLowBattery ?? 20 }
        bluetooth.includeExternalPeripherals = { [weak self] in self?.prefs.detectExternalPeripherals ?? true }
        bluetooth.onEvent = { [weak self] event in self?.bluetoothEvent(event) }
        bluetooth.start()
        prefs.$detectExternalPeripherals
            .removeDuplicates()
            .dropFirst()
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.bluetooth.poll() }
            .store(in: &cancellables)
        quota.onLow = { [weak self] account, snapshot in self?.quotaLow(account, snapshot) }
        quota.start()
        system.onEvent = { [weak self] event in self?.systemEvent(event) }
        system.onConnectivity = { [weak self] connected in self?.quota.updateConnectivity(connected) }
        system.start()

        todos.onDue = { [weak self] item in self?.todoDue(item) }
        todos.start()
        focus.onFinished = { [weak self] finished, next in self?.focusFinished(finished, next: next) }
        health.focusing = { [weak self] in self?.focus.isFocusing ?? false }
        health.onReminder = { [weak self] kind in self?.healthReminder(kind) }
        health.onGoalReached = { [weak self] in
            self?.showPeek(Peek(icon: .symbol("drop.fill", .cyan), title: "今日饮水目标达成", subtitle: "做得不错，继续保持", action: .open(.health), duration: 4, key: "health"))
        }
        health.start()
        mcp.apply(enabled: prefs.mcpEnabled, port: prefs.mcpPort)
        Publishers.CombineLatest(prefs.$mcpEnabled, prefs.$mcpPort)
            .dropFirst()
            .removeDuplicates { $0.0 == $1.0 && $0.1 == $1.1 }
            .receive(on: RunLoop.main)
            .sink { [weak self] enabled, port in
                self?.mcp.apply(enabled: enabled, port: port)
            }
            .store(in: &cancellables)
        mail.onArrival = { [weak self] item in self?.mailArrived(item) }
        mail.syncToServer = { [weak self] in self?.prefs.mailSyncOperations ?? false }
        mail.codeHideSeconds = { [weak self] in self?.prefs.mailCodeHide ?? 0 }
        prefs.$mailSyncOperations
            .removeDuplicates()
            .dropFirst()
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.mail.modeChanged() }
            .store(in: &cancellables)
        // 验证码遮挡设置一改，邮件页和阅读窗口马上按新设置显示。
        prefs.$mailCodeHide
            .removeDuplicates()
            .dropFirst()
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.mail.objectWillChange.send() }
            .store(in: &cancellables)
        shelf.start()
        clipboard.start()
        startPet()
        updater.onAvailable = { [weak self] release in
            self?.showPeek(Peek(icon: .symbol("arrow.down.circle.fill", .green), title: "岛仔 \(release.version) 可以更新了",
                                subtitle: "点这里查看更新内容", action: .openSettings("about"), duration: 6))
        }
        updater.start()

        // 专注开始 / 结束、健康提醒出现 / 消失时翅膀会伸缩。
        Publishers.Merge3(
            focus.$running.removeDuplicates().map { _ in () },
            health.$waterPending.removeDuplicates().map { _ in () },
            health.$sitPending.removeDuplicates().map { _ in () }
        )
        .dropFirst(3)
        .receive(on: RunLoop.main)
        .sink { [weak self] _ in self?.objectWillChange.send() }
        .store(in: &cancellables)

        // 在岛上输入（待办、日程、剪贴板搜索、邮件搜索）时保持展开；输入完如果鼠标已经不在岛上，照常收起。
        Publishers.CombineLatest4(todoEditor.$isEditing, eventEditor.$isEditing, clipboard.$isSearching, mail.$isSearching)
            .map { $0 || $1 || $2 || $3 }
            .removeDuplicates()
            .receive(on: RunLoop.main)
            .sink { [weak self] editing in self?.editingChanged(editing) }
            .store(in: &cancellables)

        // 提示消失后指针还停在岛上：重新判断要不要鼓起。
        $peek
            .map { $0 == nil }
            .removeDuplicates()
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.updateHovering() }
            .store(in: &cancellables)

        // 常驻组件的内容或宽度变了（天气温度、蓝牙电量、跨天……），翅膀要跟着伸缩。
        // 根视图没有直接观察这些服务：这里比较一下常驻组件的「指纹」，变了才通知重新排布。
        Publishers.MergeMany([
            performance.$latest.map { $0 != nil }.removeDuplicates().map { _ in () }.eraseToAnyPublisher(),
            quota.$snapshots.map { _ in () }.eraseToAnyPublisher(),
            weather.$snapshot.map { _ in () }.eraseToAnyPublisher(),
            bluetooth.$connected.map { _ in () }.eraseToAnyPublisher(),
            battery.$level.map { _ in () }.eraseToAnyPublisher(),
            clock.$now.map { DayKey.string($0) }.removeDuplicates().map { _ in () }.eraseToAnyPublisher(),
            prefs.$residentItems.map { _ in () }.eraseToAnyPublisher(),
            prefs.$residentBluetooth.map { _ in () }.eraseToAnyPublisher(),
            prefs.$minimalIsland.map { _ in () }.eraseToAnyPublisher(),
        ])
        .receive(on: RunLoop.main)
        .map { [weak self] _ in MainActor.assumeIsolated { self?.residentSignature ?? "" } }
        .removeDuplicates()
        .dropFirst()
        .sink { [weak self] signature in
            self?.residentKey = signature
            self?.objectWillChange.send()
        }
        .store(in: &cancellables)

        // 仅在「性能」页打开，或设置开启了收起态常驻网速时采样；进程排行只在性能页打开时收集。
        let perfPageVisible = Publishers.CombineLatest($isOpen, $page)
            .map { open, page in open && page == .performance }
        let collapsedNetworkOn = Publishers.CombineLatest(prefs.$showCollapsedWings, prefs.$residentItems)
            .map { wings, items in wings && items.contains { $0.needsPerformance } }
        performance.bind(
            visible: Publishers.CombineLatest(perfPageVisible, collapsedNetworkOn)
                .map { $0 || $1 }
                .eraseToAnyPublisher(),
            collectTopApps: perfPageVisible.eraseToAnyPublisher()
        )

        nowPlaying.$current
            .removeDuplicates { $0?.trackKey == $1?.trackKey }
            .dropFirst()
            .sink { [weak self] track in
                guard let track else { return }
                self?.trackChanged(to: track)
            }
            .store(in: &cancellables)

        battery.onPowerSourceChange = { [weak self] pluggedIn, level in
            self?.powerChanged(pluggedIn: pluggedIn, level: level)
        }

        Publishers.Merge3(
            prefs.$displayMode.map { _ in () },
            prefs.$preferredScreenID.map { _ in () },
            prefs.$preferredScreenName.map { _ in () }
        )
        .dropFirst()
        .receive(on: RunLoop.main)
        .sink { [weak self] _ in self?.refreshGeometry() }
        .store(in: &cancellables)

        Publishers.Merge3(
            prefs.$pillTopInsetOffset.removeDuplicates().map { _ in () },
            prefs.$pillWidthOffset.removeDuplicates().map { _ in () },
            prefs.$pillHeightOffset.removeDuplicates().map { _ in () }
        )
        .dropFirst()
        .receive(on: RunLoop.main)
        .sink { [weak self] _ in self?.refreshGeometry() }
        .store(in: &cancellables)

        Publishers.Merge(
            prefs.$pageOrder.map { _ in () },
            prefs.$disabledPages.map { _ in () }
        )
        .receive(on: RunLoop.main)
        .sink { [weak self] _ in
            guard let self else { return }
            if !self.prefs.isPageEnabled(self.page), let first = self.prefs.enabledPages.first {
                self.page = first
            }
        }
        .store(in: &cancellables)

        prefs.$hideInFullscreen
            .dropFirst()
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                guard let self else { return }
                self.updateFullscreen(self.frontmostFullscreen)
            }
            .store(in: &cancellables)
    }

    // MARK: - 全屏

    func updateFullscreen(_ fullscreen: Bool) {
        if frontmostFullscreen != fullscreen { frontmostFullscreen = fullscreen }
        let hide = fullscreen && prefs.hideInFullscreen
        guard hide != fullscreenHidden else { return }
        fullscreenHidden = hide
        if hide {
            setOpen(false)
            // 普通提示（切歌、电源、新消息）在全屏时没必要留着。
            if !(peek?.important ?? false) {
                peekWork?.cancel()
                peek = nil
            }
        }
    }

    func updateWindowOverlap(_ overlaps: Bool) {
        let overlaps = overlaps && prefs.avoidOverlappingWindows
        guard overlaps != windowOverlapsIsland else { return }
        // 正在点按钮、写内容、拖动或查看钉住的小岛时，等用户做完再自动避让。
        if overlaps && (staysOpen || Self.menuOpen || (isOpen && (pointerInside || openedByUser))) { return }
        windowOverlapsIsland = overlaps
        if overlaps {
            setOpen(false)
            if let peek, !peek.important {
                peekWork?.cancel()
                self.peek = nil
            }
        }
    }

    func setMovingIsland(_ moving: Bool) {
        isMovingIsland = moving
        if moving {
            leaveWork?.cancel()
            leaveWork = nil
        }
    }

    /// 已经在运行时又被打开一次（双击 .app、再次 make run）：在刘海处提示一下。
    func announceRunning() {
        if isOpen { return }
        showPeek(Peek(
            icon: .symbol("capsule.fill", .white),
            title: "岛仔已经在运行",
            subtitle: "设置在菜单栏的胶囊图标里",
            action: .open(.today),
            duration: 3
        ))
    }

    func stop() {
        cancellables.removeAll()
        hoverWork?.cancel()
        leaveWork?.cancel()
        peekWork?.cancel()
        lyrics.stop()
        nowPlaying.stop()
        calendar.stop()
        codes.stop()
        mail.stop()
        weather.stop()
        unread.stop()
        bluetooth.stop()
        performance.stop()
        quota.stop()
        system.stop()
        todos.stop()
        focus.stop()
        health.stop()
        clipboard.stop()
        pet.stop()
        updater.stop()
        battery.stop()
        clock.stop()
    }

    func refreshGeometry() {
        guard let screen = ScreenLocator.screen(
            for: prefs.displayMode,
            preferredID: prefs.preferredScreenID,
            preferredName: prefs.preferredScreenName
        ) else { return }
        let next = ScreenLocator.geometry(
            for: screen,
            pillTopInsetOffset: CGFloat(prefs.pillTopInsetOffset),
            pillWidthOffset: CGFloat(prefs.pillWidthOffset),
            pillHeightOffset: CGFloat(prefs.pillHeightOffset)
        )
        if next != geometry {
            geometry = next
        }
    }

    // MARK: - 岛仔表情

    private func startPet() {
        pet.inputs = { [weak self] in
            guard let self else { return PetModel.Inputs() }
            let lowBattery = self.battery.hasBattery && !(self.battery.isCharging || self.battery.isPluggedIn)
                && (self.battery.level ?? 100) <= max(self.prefs.batteryLowThreshold, 10)
            return PetModel.Inputs(
                playing: self.nowPlaying.current?.isPlaying ?? false,
                focusing: self.focus.running && self.focus.isFocusing,
                worried: lowBattery || self.health.waterPending || self.health.sitPending,
                hovering: self.hovering || (self.pointerInside && !self.isOpen),
                idle: HealthService.idleSeconds
            )
        }
        pet.start()
        // 喝水 → 满足；完成一个番茄 → 开心。
        health.$drunk
            .removeDuplicates()
            .scan((0, 0)) { ($0.1, $1) }
            .dropFirst()
            .filter { $0.1 > $0.0 }
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.pet.react(.satisfied) }
            .store(in: &cancellables)
        focus.$completedToday
            .removeDuplicates()
            .scan((0, 0)) { ($0.1, $1) }
            .dropFirst()
            .filter { $0.1 > $0.0 }
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.pet.react(.happy) }
            .store(in: &cancellables)
        // 状态变化时翅膀宽度可能变（开始 / 停止播放）。
        nowPlaying.$current
            .map { $0?.isPlaying ?? false }
            .removeDuplicates()
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                guard let self, self.prefs.residentItems.contains(.pet) else { return }
                self.pet.update()
            }
            .store(in: &cancellables)
    }

    // MARK: - 形态

    /// 计算当前收起状态下刘海两侧翅膀该显示的内容。
    var collapsedWingMode: CollapsedWingMode {
        guard prefs.showCollapsedWings else { return .none }
        // 极简模式：不伸出封面，只在有未读、专注、健康提醒时伸出。
        let hasMusic = prefs.showMusicWings && !prefs.minimalIsland && (nowPlaying.current?.isPlaying ?? false)
        let hasUnread = prefs.showUnreadWings && !unread.items.isEmpty
        if hasMusic && hasUnread { return .musicAndUnread }
        if hasUnread { return .unread }
        if focus.running { return .focus }
        if health.waterPending || health.sitPending { return .health }
        // 岛仔在唱的时候，封面和律动条交给岛仔。
        if hasMusic && !petIsSinging { return .music }
        return .none
    }

    var metrics: IslandMetrics {
        var m = baseMetrics
        if geometry.hasPill {
            // 药丸屏：硬件药丸悬空在屏幕顶边下方，始终使用悬浮全圆角胶囊（无顶部外翻肩，四边圆润平滑过渡）。
            m.flare = 0
            m.flareHeight = 0.5
            let collapsedPlain = !isOpen && !m.showsPeek && !m.showsLyricBelow
            if collapsedPlain {
                let half = m.bodySize.height / 2
                m.radius = half
                m.topLeft = half
                m.topRight = half
            } else if isOpen {
                m.radius = 28
                m.topLeft = 24
                m.topRight = 24
            } else {
                let r = min(m.radius, 20)
                m.radius = r
                m.topLeft = min(r, 18)
                m.topRight = min(r, 18)
            }
            return m
        }
        guard prefs.islandOutline == .pill else { return m }
        // 胶囊：去掉顶部外翻的肩，顶部两角改成圆角。
        // 有刘海的屏幕上，刘海是黑色的硬件，挨着刘海的那一角不能圆，不然刘海旁边会露出一小条菜单栏；
        // 所以每一角最多圆到这一侧伸出刘海的宽度。
        m.flare = 0
        m.flareHeight = 0.5
        let collapsedPlain = !isOpen && !m.showsPeek && !m.showsLyricBelow
        if collapsedPlain {
            m.radius = m.bodySize.height / 2
        }
        let top = collapsedPlain ? m.bodySize.height / 2 : min(m.radius, isOpen ? 16 : 14)
        if geometry.hasNotch {
            m.topLeft = min(top, max(0, m.leftWing))
            m.topRight = min(top, max(0, m.rightWing))
        } else {
            m.topLeft = top
            m.topRight = top
        }
        return m
    }

    /// 展开后顶栏两侧各要多宽才放得下：左边日期 + 图钉 + 齿轮，右边电量 + 时间（含时段和秒）。
    /// 宽度按实际文字量，不会因为开了秒、12 小时制而被截断。
    func headerSideWidth() -> CGFloat {
        let date = Formatters.monthDayWeek.string(from: clock.now)
        let left = ResidentFormat.width(date, size: 12, weight: .semibold) + 6 + 18 + 6 + 18
        // 时间用最宽的写法量（两位小时），每秒变化时宽度不变。
        var right = ResidentFormat.width(ClockOptions.current.text(hour: 10, minute: 58, second: 58), size: 12, weight: .semibold, digits: true)
        if battery.hasBattery {
            right += 26 + 6 + ResidentFormat.width("100%", size: 11, weight: .medium, digits: true) + 6
        }
        // 20：岛体左右内边距；18：离物理黑刘海圆角留足安全余量，避免日期/时间贴边。
        return (max(left, right) + 20 + 18).rounded(.up)
    }

    /// 药丸屏「方案 A」完全静止态：没有展开、悬停、提示、下方歌词或侧翼且未手动加宽加高时，
    /// 隐藏岛体底面，让物理药丸与系统原生灵动岛零毛边呈现；悬停/点按或出现播放/未读时立即丝滑浮现。
    var hidesRestingPillSurface: Bool {
        geometry.hasPill
            && prefs.pillHideWhenIdle
            && !isOpen
            && !hovering
            && peek == nil
            && !metrics.showsLyricBelow
            && metrics.leftWing <= 0.5
            && metrics.rightWing <= 0.5
            && prefs.pillWidthOffset <= 0
            && prefs.pillHeightOffset <= 0
    }

    /// 底部停靠时岛体的形状要垂直镜像（flare 挨着屏幕底边，圆角在上面）。
    /// 有物理刘海或药丸的屏幕始终贴合硬件挖孔，不受这个设置影响。
    var dockMirrored: Bool { !geometry.hasHardwareCutout && prefs.dockEdge == .bottom }

    private var baseMetrics: IslandMetrics {
        let notchWidth = geometry.notchSize.width
        let band = geometry.notchSize.height
        let baseTopInset = dockMirrored ? 0 : geometry.topInset
        let maxWing = Layout.maxWing(notchWidth: notchWidth)

        if isOpen {
            let f = CGFloat(prefs.islandSizePercent) / 100
            let side = max((Layout.openSideRoom * f / 2).rounded(), headerSideWidth())
            let width = max((Layout.openMinWidth(for: page) * f).rounded(), notchWidth + side * 2)
            // 药丸屏展开时：系统药丸/原生灵动岛在约 5.5~43.6pt 区域，顶边上提至 5pt 并给顶栏 39pt，完整包住挖孔不凸出。
            let openTopInset = geometry.hasPill ? max(3.5, baseTopInset - 2.5) : baseTopInset
            let openBand = geometry.hasPill ? max(band + 6.5, 39.0) : band
            return IslandMetrics(
                bodySize: CGSize(width: min(width, notchWidth + maxWing * 2), height: openBand + Layout.openContentHeight(for: page, scale: f)),
                leftWing: (width - notchWidth) / 2, rightWing: (width - notchWidth) / 2, centerOffsetX: 0,
                flare: 12, flareHeight: 12, radius: 30,
                band: openBand, notchWidth: notchWidth, showsPeek: false, showsLyricBelow: false, showsLyricInBar: false,
                topInset: openTopInset
            )
        }

        // 提示：左右对称地向下展开一行。
        if peek != nil {
            let width = max(notchWidth + 2 * (band * 1.25).rounded(), Layout.peekMinWidth)
            let wing = (width - notchWidth) / 2
            let peekTopInset = geometry.hasPill ? max(4.0, baseTopInset - 2.0) : baseTopInset
            let peekBand = geometry.hasPill ? max(band + 4.5, 37.0) : band
            return IslandMetrics(
                bodySize: CGSize(width: width, height: peekBand + Layout.peekHeight),
                leftWing: wing, rightWing: wing, centerOffsetX: 0,
                flare: geometry.hasNotch ? 6 : 10, flareHeight: geometry.hasNotch ? 6 : 10, radius: 18,
                band: peekBand, notchWidth: notchWidth, showsPeek: true, showsLyricBelow: false, showsLyricInBar: false,
                topInset: peekTopInset
            )
        }

        let line = prefs.minimalIsland ? nil : lyrics.collapsedLine
        let inBar = line != nil && prefs.collapsedLyricsPlacement == .menuBarLeft
        let below = line != nil && prefs.collapsedLyricsPlacement == .belowNotch
        let wings = collapsedWings(band: band, reserveLeft: inBar ? Layout.lyricInBarWidth : 0)
        var left = wings.left
        var right = wings.right
        if inBar {
            // 歌词放在菜单栏里、刘海左边，只往左长，不挡下方的应用窗口，也不挡右边的状态栏图标。
            left += Layout.lyricInBarWidth
        }
        // 悬停时轻轻鼓起一点，提示马上要展开；药丸屏同步微提 1pt 让四边均匀向外呼吸膨胀。
        if hovering {
            left += Layout.hoverSwell
            right += Layout.hoverSwell
        }
        left = min(left, maxWing)
        right = min(right, maxWing)

        var size = CGSize(width: notchWidth + left + right, height: band)
        if below {
            let extra = max(0, Layout.lyricRowMinWidth - size.width)
            left += extra / 2
            right += extra / 2
            size.width += extra
            size.height += Layout.lyricRowHeight
        }
        if hovering { size.height += Layout.hoverSwell * 0.6 }
        let collapsedTopInset = (geometry.hasPill && hovering && !below) ? max(4.0, baseTopInset - 1.0) : baseTopInset

        let radius: CGFloat
        if below {
            radius = 14
        } else if geometry.hasNotch {
            radius = min(band * 0.38, 12)
        } else {
            radius = size.height / 2
        }
        let flare: CGFloat = geometry.hasNotch ? 6 : 10
        return IslandMetrics(
            bodySize: size,
            leftWing: left, rightWing: right,
            // 岛体中心相对刘海中心的偏移：左边长、右边短时整体往左挪，刘海仍然对齐。
            centerOffsetX: (right - left) / 2,
            flare: flare, flareHeight: flare, radius: radius,
            band: band, notchWidth: notchWidth, showsPeek: false, showsLyricBelow: below, showsLyricInBar: inBar,
            topInset: collapsedTopInset,
            residentLeft: wings.residentLeft, residentRight: wings.residentRight
        )
    }

    /// 临时内容（放歌、未读、专注、健康提醒）在两侧各占多宽（含留白，不含常驻组件和歌词）。
    func primaryWings(band: CGFloat) -> (left: CGFloat, right: CGFloat) {
        let unit = (band * 1.25).rounded()
        let leftOnly = prefs.wingDirection == .leftOnly
        switch collapsedWingMode {
        case .none:
            return (0, 0)
        case .music:
            return leftOnly ? (unit + 22, 0) : (unit, unit)
        case .unread:
            return leftOnly ? (unit + 30, 0) : (unit, unit)
        case .musicAndUnread:
            return leftOnly ? (unit + 32, 0) : (unit, unit)
        case .focus:
            return leftOnly ? (unit + 40, 0) : (unit + 14, unit + 14)
        case .health:
            let both = health.waterPending && health.sitPending
            return leftOnly ? (unit + (both ? 16 : 2), 0) : (unit, unit + 8)
        }
    }

    /// 收起时两侧翅膀的排布（临时内容 + 排得下的常驻组件，不含歌词）。
    func collapsedWings(band: CGFloat, reserveLeft: CGFloat = 0) -> WingPlan {
        let maxWing = Layout.maxWing(notchWidth: geometry.notchSize.width) - Layout.hoverSwell
        return wingPlan(
            band: band,
            primary: primaryWings(band: band),
            leftBudget: max(0, maxWing - reserveLeft),
            rightBudget: max(0, maxWing)
        )
    }

    /// 可交互区域（屏幕坐标）。窗口只在指针进入这里时才接收鼠标，其余区域点击穿透。
    func hitRect(canvas: CGRect, includeAnchor: Bool = true) -> CGRect {
        // 全屏隐藏时整座岛都不接收鼠标，免得挡住全屏应用顶部的工具栏。
        if fullscreenHidden && peek == nil { return .zero }
        if showsAvoidanceHandle {
            let offset = geometry.hasHardwareCutout ? (geometry.topInset + geometry.notchSize.height + (geometry.hasPill ? 2 : 0)) : 0
            let y = dockMirrored ? canvas.minY : canvas.maxY - offset - Layout.avoidanceHandle.height
            return CGRect(x: canvas.midX - Layout.avoidanceHandle.width / 2, y: y,
                          width: Layout.avoidanceHandle.width, height: Layout.avoidanceHandle.height)
        }
        let m = metrics
        let width = m.shapeWidth
        let topInset = dockMirrored ? 0 : m.topInset
        // 底部停靠时岛体贴着画布下边（见 IslandRootView 的 dockMirrored 对齐），其余情况贴着上边再下移 topInset。
        let edgeY = dockMirrored ? canvas.minY : canvas.maxY - topInset - m.bodySize.height
        let rect = CGRect(
            x: canvas.midX + m.centerOffsetX - width / 2,
            y: edgeY,
            width: width,
            height: m.bodySize.height
        )
        var result = isOpen ? rect.insetBy(dx: -8, dy: -10) : rect.insetBy(dx: -6, dy: -4)
        // 药丸屏收起态将顶部感应区平滑延伸至屏幕上沿，光标甩到顶边也能轻松唤醒。
        if !dockMirrored && geometry.hasPill && !isOpen && result.maxY < canvas.maxY {
            result.size.height += canvas.maxY - result.maxY
        }
        // 极简细线模式下适当放大感应热区，鼠标移到细线附近即可轻松唤醒。
        if !isOpen && prefs.minimalIsland && prefs.minimalHoverExpand {
            result = result.insetBy(dx: -18, dy: -7)
            if dockMirrored {
                result.size.height += 7
            } else {
                result.origin.y -= 7
                result.size.height += 7
            }
        }
        if isOpen, includeAnchor, let anchor = tapAnchor {
            let anchorY = dockMirrored ? canvas.minY : canvas.maxY - topInset - anchor.height
            result = result.union(CGRect(x: canvas.midX + anchor.minX, y: anchorY, width: anchor.width, height: anchor.height))
        }
        return result
    }

    // MARK: - 悬停开合与页面切换

    /// `overNotch`：指针在刘海附近。只有这里悬停才自动展开——翅膀和菜单栏里的歌词可能伸得比展开后的岛还宽，
    /// 停在那里自动展开后指针就落在岛外，马上又收起，会来回闪。那些地方点一下展开。
    /// `moved`：这次检查时指针有没有动过。指针没动、是岛自己变小了（切到矮一点的页面），不算「移开」。
    func pointer(inside: Bool, overNotch: Bool, moved: Bool = true) {
        let enteredNotch = overNotch && !pointerOverNotch
        pointerOverNotch = overNotch
        // 按着鼠标（拖东西经过刘海）时不鼓起、不悬停展开；拖文件由拖放单独处理。
        let buttonDown = NSEvent.pressedMouseButtons & 1 != 0

        if inside != pointerInside {
            if !inside && isOpen && !moved { return }
            pointerInside = inside
            updateHovering()
            if inside {
                leaveWork?.cancel()
                leaveWork = nil
            } else {
                hoverWork?.cancel()
                hoverWork = nil
                if isOpen && !staysOpen { scheduleLeave(after: prefs.leaveDelay) }
            }
        }

        guard inside, !isOpen, !buttonDown, !showsAvoidanceHandle, !prefs.clickToExpand else {
            if !overNotch || prefs.clickToExpand { hoverWork?.cancel(); hoverWork = nil }
            return
        }
        if overNotch {
            guard enteredNotch || hoverWork == nil else { return }
            hoverWork?.cancel()
            let work = DispatchWorkItem { [weak self] in
                MainActor.assumeIsolated {
                    guard let self, self.pointerInside, self.pointerOverNotch, NSEvent.pressedMouseButtons & 1 == 0 else { return }
                    self.setOpen(true)
                }
            }
            hoverWork = work
            DispatchQueue.main.asyncAfter(deadline: .now() + prefs.hoverDelay, execute: work)
        } else {
            hoverWork?.cancel()
            hoverWork = nil
        }
    }

    /// 指针离开后过一会儿收起。到点时还按着鼠标（拖进度条、选文字）或开着菜单（选日历、提醒时间），再等等。
    private func scheduleLeave(after delay: TimeInterval) {
        leaveWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated {
                guard let self, self.isOpen, !self.pointerInside, !self.staysOpen else { return }
                if NSEvent.pressedMouseButtons != 0 || Self.menuOpen {
                    self.scheduleLeave(after: 0.3)
                    return
                }
                self.setOpen(false)
            }
        }
        leaveWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    /// 岛上的下拉菜单、日期选择正开着（它们是单独的窗口，指针移过去不算离开小岛）。
    static var menuOpen: Bool {
        // 菜单正在跟踪鼠标时主线程处于 eventTracking 模式。
        if RunLoop.main.currentMode == .eventTracking { return true }
        return NSApp.windows.contains { window in
            window.isVisible && window.level.rawValue >= NSWindow.Level.popUpMenu.rawValue
                && !String(describing: type(of: window)).contains("ToolTip")
        }
    }

    /// 在翅膀、菜单栏里的歌词上点开时，记下收起的岛当时占的位置（相对画布中心、贴顶）。
    /// 展开后这块也算在岛上，直到指针移进展开后的岛——否则指针落在岛外，再点一下会穿透到下面的应用、岛跟着收起。
    private(set) var tapAnchor: CGRect?

    var hasTapAnchor: Bool { tapAnchor != nil }

    func clearTapAnchor() { tapAnchor = nil }

    /// 悬停自动展开的区域：刘海/药丸本身，加上两侧各一小段（不超过展开后岛的宽度，展开后指针一定还在岛上）。
    func hoverOpenRect(canvas: CGRect) -> CGRect {
        let m = metrics
        let margin: CGFloat = 64
        let left = min(m.leftWing, margin)
        let right = min(m.rightWing, margin)
        let topInset = dockMirrored ? 0 : m.topInset
        let height = m.band + Layout.hoverSwell + 6 + (geometry.hasPill && !dockMirrored ? topInset : 0)
        let y = dockMirrored ? canvas.minY : canvas.maxY - height
        return CGRect(
            x: canvas.midX - m.notchWidth / 2 - left - 6,
            y: y,
            width: m.notchWidth + left + right + 12,
            height: height
        )
    }

    private func updateHovering() {
        let next = pointerInside && !isOpen && peek == nil && NSEvent.pressedMouseButtons & 1 == 0
        if next != hovering { hovering = next }
    }

    func setOpen(_ open: Bool, quick: Bool = false, requested: Bool = false) {
        if !open || requested { openedByUser = open }
        hoverWork?.cancel()
        leaveWork?.cancel()
        if !open { tapAnchor = nil }
        defer { updateHovering() }
        if !open && isPinnedOpen {
            isPinnedOpen = false
        }
        if !open {
            todoEditor.cancel()
            eventEditor.cancel()
            clipboard.endSearch()
            mail.endSearch()
        }
        guard open != isOpen else { return }
        if open {
            peekWork?.cancel()
            peek = nil
            if !prefs.isPageEnabled(page), let first = prefs.enabledPages.first {
                page = first
            }
        }
        isOpen = open
        if open {
            nowPlaying.refresh()
            if quick {
                // 拖文件进来时直接显示，不做依次浮现，减少拖动中的动画。
                revealed = true
            } else {
                // 先让内容处于「未浮现」状态，展开页出现时（onAppear）再依次浮现。
                // 再加一道保险：0.3 秒后一定显示出来，不会留下一座空岛。
                revealed = false
                DispatchQueue.main.async { [weak self] in
                    MainActor.assumeIsolated { self?.revealContent() }
                }
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in
                    MainActor.assumeIsolated {
                        guard let self, self.isOpen, !self.revealed else { return }
                        self.revealed = true
                    }
                }
            }
        } else {
            revealed = false
        }
    }

    func togglePinnedOpen() {
        guard isOpen else { return }
        isPinnedOpen.toggle()
        if isPinnedOpen {
            leaveWork?.cancel()
            leaveWork = nil
        } else if !pointerInside {
            setOpen(false)
        }
    }

    /// 跳转到指定页面（若该页已被隐藏则先切过去；通常用于今日页快捷跳转）。
    func openPage(_ target: IslandPage) {
        page = target
        setOpen(true, requested: true)
    }

    @discardableResult
    func openPageShortcut(at index: Int) -> Bool {
        let pages = prefs.enabledPages
        guard pages.indices.contains(index) else { return false }
        withAnimation(Motion.page) { openPage(pages[index]) }
        return true
    }

    /// 滚轮或快捷键前后翻页，只在已启用页面内切换。
    func stepPage(by delta: Int) {
        let pages = prefs.enabledPages
        guard pages.count > 1, delta != 0 else { return }
        let currentIndex = pages.firstIndex(of: page) ?? 0
        let nextIndex = min(max(currentIndex + (delta > 0 ? 1 : -1), 0), pages.count - 1)
        guard nextIndex != currentIndex else { return }
        withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) {
            page = pages[nextIndex]
        }
    }

    // MARK: - 提示

    func showPeek(_ next: Peek) {
        guard !isOpen else { return }
        if (fullscreenHidden || showsAvoidanceHandle) && !next.important { return }
        peekWork?.cancel()
        var next = next
        if let current = peek, let key = next.key, current.key == key {
            // 连续调音量、连续切输入法：原地更新，不重新弹出。
            next.id = current.id
        }
        peek = next
        updateHovering()
        let work = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated {
                self?.peek = nil
                self?.updateHovering()
            }
        }
        peekWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + (next.duration ?? Layout.peekDuration), execute: work)
    }

    /// 点按收起状态的小岛：提示带动作时执行动作，否则展开。
    /// 点收起的小岛。`target`：点的是某个常驻组件时，打开它对应的页。
    func tapCollapsed(open target: IslandPage? = nil) {
        guard let action = peek?.action else {
            // 点在刘海外侧：记下收起的岛的位置，展开后这块也算在岛上（见 tapAnchor）。
            let outside = !pointerOverNotch
            let tappedLyric = outside && metrics.showsLyricInBar
            if outside {
                let m = metrics
                tapAnchor = CGRect(x: m.centerOffsetX - m.shapeWidth / 2 - 6, y: 0, width: m.shapeWidth + 12, height: m.bodySize.height + 6)
            }
            if let target, prefs.isPageEnabled(target) {
                page = target
            } else if !unread.items.isEmpty && !(nowPlaying.current?.isPlaying ?? false) {
                // 有未读、又没在放歌时，点小岛直接看消息。
                page = .messages
            } else if health.waterPending || health.sitPending {
                // 有待处理的健康提醒：直接打开对应的那一屏。
                health.showSit = !health.waterPending
                page = .health
            } else if focus.running {
                page = .focus
            } else if tappedLyric {
                // 点的是菜单栏里的歌词：打开音乐页，歌词就在右边。
                page = .music
            }
            // 点开的直接显示内容，不做依次浮现。
            setOpen(true, quick: true)
            return
        }
        switch action {
        case .drinkWater:
            health.drink()
            showPeek(Peek(icon: .symbol("drop.fill", .cyan), title: "已记录 \(health.serving) ml",
                          subtitle: "今天 " + FocusHealthSettings.liters(health.drunk) + " / " + FocusHealthSettings.liters(health.waterGoal),
                          action: .open(.health), duration: 2.2, key: "health"))
        case .standUp:
            health.stoodUp()
            showPeek(Peek(icon: .symbol("figure.walk", .green), title: "久坐计时已重新开始", subtitle: "\(health.sitMinutes) 分钟后再提醒",
                          action: .open(.health), duration: 2.2, key: "health"))
        case .copy(let code):
            codes.copy(code)
            // 带上动作：全屏隐藏时也能显示「已复制」。
            showPeek(Peek(icon: .symbol("checkmark.circle.fill", .green), title: "已复制 \(code)", subtitle: nil, action: .copy(code), duration: 1.6, important: true))
        case .open(let target):
            page = target
            setOpen(true)
        case .openURL(let url):
            NSWorkspace.shared.open(url)
            peekWork?.cancel()
            peek = nil
        case .openSettings(let tab):
            peekWork?.cancel()
            peek = nil
            NotificationCenter.default.post(name: .daozaiOpenSettings, object: tab)
        case .openApp(let url):
            let configuration = NSWorkspace.OpenConfiguration()
            configuration.activates = true
            NSWorkspace.shared.openApplication(at: url, configuration: configuration)
            peekWork?.cancel()
            peek = nil
        }
    }

    private func bluetoothEvent(_ event: BluetoothService.Event) {
        switch event {
        case .connected(let device):
            guard prefs.peekOnBluetoothConnect else { return }
            var detail = "已连接"
            if let summary = device.batterySummary { detail += " · 电量 \(summary)" }
            let low = prefs.bluetoothLowBattery > 0 && (device.lowest ?? 100) <= prefs.bluetoothLowBattery
            if low { detail += "，电量低" }
            showPeek(Peek(icon: .symbol(device.kind.symbol, low ? .orange : .white), title: device.name, subtitle: detail, action: .open(.devices), duration: 3.5))
        case .disconnected(let device):
            guard prefs.peekOnBluetoothDisconnect else { return }
            showPeek(Peek(icon: .symbol(device.kind.symbol, .gray), title: device.name, subtitle: "已断开", action: .open(.devices), duration: 2.5))
        case .lowBattery(let device, let level):
            showPeek(Peek(icon: .symbol("battery.25percent", level <= 10 ? .red : .orange), title: "\(device.name) 电量低", subtitle: "剩余 \(level)%，记得充电", action: .open(.devices), duration: 6))
        }
    }

    private func quotaLow(_ account: QuotaAccount, _ snapshot: QuotaSnapshot) {
        showPeek(Peek(
            icon: .symbol("chart.pie.fill", (snapshot.lowest ?? 0) < 5 ? .red : .orange),
            title: "\(account.alias) 额度快用完了",
            subtitle: snapshot.summary,
            action: .open(.quota),
            duration: 6
        ))
    }

    private func messagesArrived(_ item: UnreadItem) {
        guard prefs.peekOnUnread, !isOpen else { return }
        // 同一个应用 20 秒内只提示一次，群聊刷屏时不至于一直弹。
        let now = Date()
        if let last = lastUnreadPeek[item.id], now.timeIntervalSince(last) < 20 { return }
        lastUnreadPeek[item.id] = now
        let detail = item.count.value == nil ? "有新消息" : "\(item.count.text) 条未读"
        showPeek(Peek(
            icon: item.appURL.map { .app($0.path) } ?? .symbol("bubble.left.fill", .green),
            title: item.name,
            subtitle: "\(detail) · 点按打开",
            action: item.appURL.map { .openApp($0) } ?? .open(.messages),
            duration: 4
        ))
    }

    private func codeArrived(_ entry: CodeEntry) {
        if prefs.autoCopyCodes {
            codes.copy(entry.code)
        }
        // 小岛展开时不弹提示，「验证码」页里已经能看到。
        if isOpen {
            page = .codes
            return
        }
        showPeek(Peek(
            icon: .symbol("key.fill", .yellow),
            title: "验证码 \(entry.code)",
            subtitle: prefs.autoCopyCodes ? "\(entry.sourceLabel) · 已复制" : "\(entry.sender) · 点按复制",
            action: .copy(entry.code),
            duration: 15,
            important: true
        ))
    }

    private func eventUpcoming(_ event: AgendaEvent, minutes: Int) {
        let when = minutes <= 0 ? "现在开始" : "\(minutes) 分钟后开始"
        let place = event.location.isEmpty ? "" : " · \(event.location)"
        showPeek(Peek(
            icon: .symbol("calendar", .orange),
            title: event.title,
            subtitle: event.meetingURL != nil ? "\(when) · 点按加入会议" : "\(when)\(place)",
            action: event.meetingURL.map { .openURL($0) } ?? .open(.agenda),
            duration: 10,
            important: true
        ))
    }

    private func trackChanged(to track: NowPlaying) {
        // 启动后几秒内的首次读取不算切歌。
        guard prefs.peekOnTrackChange,
              track.isPlaying,
              Date().timeIntervalSince(startedAt) > 4 else { return }
        showPeek(Peek(icon: .artwork, title: track.displayTitle, subtitle: track.artist.isEmpty ? nil : track.artist))
    }

    private func powerChanged(pluggedIn: Bool, level: Int?) {
        guard prefs.peekOnPowerChange else { return }
        let percent = level.map { "\($0)%" }
        if pluggedIn {
            showPeek(Peek(icon: .symbol("bolt.fill", .green), title: "已接通电源", subtitle: percent))
        } else {
            showPeek(Peek(icon: .symbol(BatteryGlyph.symbol(level: level ?? 100, charging: false), .white),
                          title: "正在使用电池", subtitle: percent))
        }
    }

    // MARK: - 置物架拖放

    /// 文件拖到岛上：马上展开到「置物」页（不等悬停延迟）。
    func filesDragEntered() {
        dragExitWork?.cancel()
        dragExitWork = nil
        if !isDraggingFiles { isDraggingFiles = true }
        hoverWork?.cancel()
        leaveWork?.cancel()
        shelf.tab = .files
        if !isOpen {
            page = .shelf
            setOpen(true, quick: true)
        } else if page != .shelf {
            withAnimation(Motion.page) { page = .shelf }
        }
    }

    /// 拖着文件离开岛：稍等一下再收（拖动时指针常常短暂越过边缘）。
    func filesDragExited() {
        dragExitWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.isDraggingFiles = false
                guard !self.pointerInside, !self.staysOpen else { return }
                self.setOpen(false)
            }
        }
        dragExitWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35, execute: work)
    }

    func filesDropped(_ urls: [URL]) {
        dragExitWork?.cancel()
        isDraggingFiles = false
        let added = withAnimation(.spring(response: 0.4, dampingFraction: 0.78)) { shelf.add(urls) }
        if added == 0 && !urls.isEmpty {
            flashShelfNotice(urls.count == 1 ? "已经在置物架上了" : "这些文件都已经在置物架上了")
        }
    }

    /// 置物页上方短暂显示的一句话。
    @Published private(set) var shelfNotice: String?

    private func flashShelfNotice(_ text: String) {
        shelfNotice = text
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.8) { [weak self] in
            MainActor.assumeIsolated {
                if self?.shelfNotice == text { self?.shelfNotice = nil }
            }
        }
    }

    // MARK: - 待办、专注、健康

    private func editingChanged(_ editing: Bool) {
        isEditing = editing
        guard !editing, isOpen, !isPinnedOpen, !pointerInside else { return }
        scheduleLeave(after: max(prefs.leaveDelay, 0.4))
    }

    /// 展开页出现后让内容依次浮现。
    func revealContent() {
        guard isOpen, !revealed else { return }
        withAnimation(Motion.reveal) { revealed = true }
    }

    private func mailArrived(_ item: MailItem) {
        // 带验证码的邮件由验证码提示负责，这里不重复弹。
        guard prefs.peekOnNewMail, item.code == nil, !prefs.mailCodeOnly else { return }
        showPeek(Peek(
            icon: .symbol("envelope.fill", Color(red: 0.35, green: 0.62, blue: 1)),
            title: item.from,
            subtitle: item.subject,
            action: .open(.mail),
            duration: 5,
            key: "mail"
        ))
    }

    private func todoDue(_ item: TodoItem) {
        showPeek(Peek(
            icon: .symbol("checklist", Color(red: 0.62, green: 0.58, blue: 1)),
            title: "待办到时间了",
            subtitle: item.text,
            action: .open(.todo),
            duration: 12,
            important: true
        ))
    }

    private func focusFinished(_ finished: FocusTimer.Phase, next: FocusTimer.Phase) {
        let resting = next == .rest
        showPeek(Peek(
            icon: .symbol(resting ? "cup.and.saucer.fill" : "timer", resting ? FocusPage.rest : FocusPage.focusTop),
            title: finished == .focus ? "专注完成" : "休息结束",
            subtitle: resting ? "休息 \(focus.restMinutes) 分钟吧 · 点按打开" : "继续专注 \(focus.focusMinutes) 分钟？点按打开",
            action: .open(.focus),
            duration: 10,
            important: true
        ))
    }

    func toggleMinimalMode() {
        prefs.minimalIsland.toggle()
    }

    func dismissHealthBanner() {
        healthBannerWork?.cancel()
        healthBannerWork = nil
        if expandedHealthBanner != nil {
            expandedHealthBanner = nil
        }
    }

    private func showExpandedHealthBanner(_ kind: HealthService.Kind) {
        healthBannerWork?.cancel()
        expandedHealthBanner = kind
        let work = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated { self?.expandedHealthBanner = nil }
        }
        healthBannerWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 12, execute: work)
    }

    private func healthReminder(_ kind: HealthService.Kind) {
        if isOpen {
            if page != .health {
                showExpandedHealthBanner(kind)
            }
            return
        }
        switch kind {
        case .water:
            showPeek(Peek(icon: .symbol("drop.fill", .cyan), title: "喝水时间到了",
                          subtitle: "喝 \(health.serving) ml 水吧 · 点按记录", action: .drinkWater, duration: 10, key: "health"))
        case .sit:
            showPeek(Peek(icon: .symbol("figure.walk", .green), title: "已经坐了 \(health.sitMinutes) 分钟",
                          subtitle: "起来走走 · 活动后点按确认", action: .standUp, duration: 10, key: "health"))
        }
    }

    private func systemEvent(_ event: SystemStatusMonitor.Event) {
        switch event {
        case .volume(let level, let muted):
            guard prefs.peekOnVolumeChange else { return }
            let symbol = muted ? "speaker.slash.fill" : (level < 34 ? "speaker.wave.1.fill" : (level < 67 ? "speaker.wave.2.fill" : "speaker.wave.3.fill"))
            showPeek(Peek(icon: .symbol(symbol, .white), title: muted ? "静音" : "音量", subtitle: muted ? nil : "\(level)%",
                          duration: 1.4, key: "volume", progress: muted ? 0 : Double(level) / 100))
        case .audioOutput(let name, let volume):
            guard prefs.peekOnVolumeChange else { return }
            showPeek(Peek(icon: .symbol("hifispeaker.fill", .white), title: name, subtitle: volume.map { "已切换输出 · 音量 \($0)%" } ?? "已切换输出",
                          duration: 2, key: "volume", progress: volume.map { Double($0) / 100 }))
        case .capsLock(let on):
            guard prefs.peekOnCapsLock else { return }
            showPeek(Peek(icon: .symbol(on ? "capslock.fill" : "capslock", on ? .green : .white), title: on ? "大写锁定已打开" : "大写锁定已关闭",
                          duration: 1.2, key: "capslock"))
        case .inputSource(let name):
            guard prefs.peekOnInputSourceChange else { return }
            showPeek(Peek(icon: .symbol("keyboard", .white), title: name, subtitle: "输入法", duration: 1.2, key: "input"))
        case .network(let connected, let kind):
            guard prefs.peekOnNetworkChange else { return }
            showPeek(Peek(icon: .symbol(connected ? (kind == "Wi-Fi" ? "wifi" : "network") : "wifi.slash", connected ? .green : .orange),
                          title: connected ? "已连接\(kind)" : "网络已断开", subtitle: connected ? nil : "恢复后会自动刷新",
                          duration: 2.5, key: "network"))
        }
    }

    private func batteryLow(_ level: Int) {
        let urgent = level <= 10
        showPeek(Peek(
            icon: .symbol(BatteryGlyph.symbol(level: level, charging: false), urgent ? .red : .orange),
            title: "电脑电量低（\(level)%）",
            subtitle: urgent ? "请尽快连接电源，以免自动睡眠" : "记得接通电源",
            action: .open(.today),
            duration: urgent ? 8 : 6,
            important: urgent
        ))
    }
}
