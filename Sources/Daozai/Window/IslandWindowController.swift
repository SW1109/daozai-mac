import AppKit
import Combine
import SwiftUI

/// 摆放面板、跟踪指针、切换点击穿透。
///
/// 岛仔 Windows 版用窗口区域裁剪实现不规则命中；macOS 上改为：
/// 指针在岛体范围内时 `ignoresMouseEvents = false`，离开后恢复穿透。
@MainActor
final class IslandWindowController {
    private let model: IslandModel
    private let panel: IslandPanel
    private let hotKeyManager = GlobalHotKeyManager()
    private var monitors: [Any] = []
    private var observers: [(NotificationCenter, NSObjectProtocol)] = []
    private var cancellables = Set<AnyCancellable>()
    private var fallbackTimer: Timer?
    private var fullscreenTimer: Timer?
    private var screenDrag: (pointer: CGPoint, origin: CGPoint)?
    private var scrollAccumulatorX: CGFloat = 0
    private var scrollAccumulatorY: CGFloat = 0
    private var lastWheelPageSwitch = Date.distantPast
    private var oledTimer: Timer?
    /// OLED 像素偏移走到第几步（对应岛仔 oled_shift.rs：0 → 3 → -3 → 0，每步 1 像素、45 秒）。
    private var oledStep = 0

    init(model: IslandModel) {
        self.model = model
        panel = IslandPanel(contentRect: CGRect(origin: .zero, size: Layout.canvas))
        let root = IslandRootView(model: model, player: model.nowPlaying, prefs: model.prefs, lyrics: model.lyrics, unread: model.unread)
        let host = FirstMouseHostingView(rootView: root)
        // 窗口尺寸固定，不随 SwiftUI 内容变化；清掉隐式 safeArea 避免与面板坐标冲突。
        host.sizingOptions = []
        host.safeAreaRegions = []
        host.frame = CGRect(origin: .zero, size: Layout.canvas)
        host.autoresizingMask = [.width, .height]
        // 拖放交给外层容器处理（见 IslandContainerView）。
        host.unregisterDraggedTypes()
        let container = IslandContainerView(frame: CGRect(origin: .zero, size: Layout.canvas))
        container.model = model
        container.addSubview(host)
        panel.contentView = container
        model.moveIsland = { [weak self] finished in self?.handleScreenDrag(finished: finished) }
    }

    func start() {
        reposition()
        applyCaptureSetting(model.prefs.hideFromCapture)
        panel.orderFrontRegardless()
        installMonitors()
        installObservers()

        // 兜底：偶尔漏掉鼠标事件（切换桌面、睡眠唤醒）时也能恢复正确的穿透状态。
        let timer = Timer(timeInterval: 0.5, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                if self.model.isMovingIsland && NSEvent.pressedMouseButtons & 1 == 0 {
                    self.handleScreenDrag(finished: true)
                } else {
                    self.trackPointer()
                }
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        fallbackTimer = timer

        // 全屏与窗口重叠共享一次窗口快照。切换应用或桌面时立即更新。
        let fullscreen = Timer(timeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.checkWindowStatus() }
        }
        fullscreen.tolerance = 0.3
        RunLoop.main.add(fullscreen, forMode: .common)
        fullscreenTimer = fullscreen
        checkWindowStatus()

        let oled = Timer(timeInterval: 45, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.oledTick() }
        }
        oled.tolerance = 5
        RunLoop.main.add(oled, forMode: .common)
        oledTimer = oled

        hotKeyManager.onTrigger = { [weak self] in
            guard let self else { return }
            if self.model.isOpen {
                self.model.setOpen(false)
            } else {
                self.model.setOpen(true, requested: true)
                self.focusForShortcuts()
            }
        }
        hotKeyManager.onToggleMinimal = { [weak self] in
            self?.model.toggleMinimalMode()
        }
        hotKeyManager.register(model.prefs.toggleHotKey)
        hotKeyManager.registerMinimal(model.prefs.minimalHotKey)
    }

    /// 0 → 1 → 2 → 3 → 2 → … → -3 → … → 0，一个来回 12 步。
    static func oledOffset(_ step: Int) -> Int {
        let max = 3
        let phase = ((step % (max * 4)) + max * 4) % (max * 4)
        if phase <= max { return phase }
        if phase <= max * 3 { return max * 2 - phase }
        return phase - max * 4
    }

    private func oledTick() {
        // 展开、有提示、避让或鼠标在岛上时不动，回到收起静止再继续。
        guard !model.showsAvoidanceHandle, model.prefs.oledShift, !model.geometry.hasHardwareCutout, !model.isOpen, model.peek == nil, panel.ignoresMouseEvents else { return }
        oledStep += 1
        placePanel()
    }

    func focusForShortcuts() {
        panel.makeKey()
    }

    func stop() {
        hotKeyManager.unregister()
        model.moveIsland = nil
        oledTimer?.invalidate()
        oledTimer = nil
        monitors.forEach { NSEvent.removeMonitor($0) }
        monitors.removeAll()
        observers.forEach { center, token in center.removeObserver(token) }
        observers.removeAll()
        cancellables.removeAll()
        fallbackTimer?.invalidate()
        fallbackTimer = nil
        fullscreenTimer?.invalidate()
        fullscreenTimer = nil
    }

    // MARK: - 窗口避让

    private func checkWindowStatus() {
        guard !model.isMovingIsland else { return }
        guard let screen = ScreenLocator.screen(
            for: model.prefs.displayMode,
            preferredID: model.prefs.preferredScreenID,
            preferredName: model.prefs.preferredScreenName
        ) else { return }
        let frame = panel.frame
        let band = model.geometry.notchSize.height
        let width = min(frame.width, Layout.openMinWidth * CGFloat(model.prefs.islandSizePercent) / 100)
        let depth = (model.dockMirrored ? 0 : model.geometry.topInset) + band + 74
        let area = CGRect(x: frame.midX - width / 2,
                          y: model.dockMirrored ? frame.minY : frame.maxY - depth,
                          width: width, height: depth)
        let state = FullscreenDetector.status(on: screen, avoidanceArea: model.prefs.avoidOverlappingWindows ? area : nil)
        model.updateFullscreen(state.fullscreen)
        model.updateWindowOverlap(state.overlap)
    }

    // MARK: - 摆放

    private func reposition() {
        model.refreshGeometry()
        placePanel()
    }

    private func placePanel() {
        guard !model.isMovingIsland else { return }
        let geometry = model.geometry
        let size = Layout.canvas
        // 有刘海或药丸时永远对准硬件挖孔；无挖孔外接屏的胶囊可以放到顶部偏左，避开右边的状态栏图标。
        var centerX = geometry.screenFrame.midX
        if !geometry.hasHardwareCutout && model.prefs.pillHorizontalPosition == .left {
            centerX = geometry.screenFrame.minX + max(260, geometry.screenFrame.width * 0.24)
        }
        // OLED 像素偏移：只用于无硬件挖孔的外接屏胶囊（硬件挖孔处挪动会露边），只左右挪。
        if !geometry.hasHardwareCutout && model.prefs.oledShift {
            centerX += CGFloat(Self.oledOffset(oledStep))
        }
        let frame = CGRect(
            x: (centerX - size.width / 2).rounded(),
            y: model.dockMirrored ? geometry.screenFrame.minY : geometry.screenFrame.maxY - size.height,
            width: size.width,
            height: size.height
        )
        if panel.frame != frame {
            panel.setFrame(frame, display: true)
        }
        trackPointer()
    }

    private func handleScreenDrag(finished: Bool) {
        let pointer = NSEvent.mouseLocation
        if finished {
            guard screenDrag != nil else { return }
            screenDrag = nil
            model.setMovingIsland(false)
            if let target = ScreenLocator.screen(containing: pointer), target.frame != model.geometry.screenFrame {
                model.prefs.preferredScreenID = ScreenLocator.screenID(target)
                model.prefs.preferredScreenName = target.localizedName
                model.prefs.displayMode = .specific
            }
            // 松手落在屏幕间隙或原屏时回到原停靠位置。
            reposition()
            checkWindowStatus()
            return
        }
        guard model.isOpen, !model.isEditing, NSScreen.screens.count > 1 else { return }
        if screenDrag == nil {
            screenDrag = (pointer, panel.frame.origin)
            model.setMovingIsland(true)
        }
        guard let drag = screenDrag else { return }
        // 直接用 AppKit 全局坐标跟随，不受窗口移动、屏幕排列或缩放影响。
        panel.setFrameOrigin(CGPoint(x: drag.origin.x + pointer.x - drag.pointer.x,
                                     y: drag.origin.y + pointer.y - drag.pointer.y))
    }

    private func applyCaptureSetting(_ hide: Bool) {
        panel.sharingType = hide ? .none : .readOnly
    }

    // MARK: - 指针

    private func installMonitors() {
        let moves: NSEvent.EventTypeMask = [.mouseMoved, .leftMouseDragged, .rightMouseDragged]
        if let monitor = NSEvent.addGlobalMonitorForEvents(matching: moves, handler: { [weak self] _ in
            MainActor.assumeIsolated { self?.trackPointer() }
        }) {
            monitors.append(monitor)
        }
        if let monitor = NSEvent.addLocalMonitorForEvents(matching: moves, handler: { [weak self] event in
            MainActor.assumeIsolated { self?.trackPointer() }
            return event
        }) {
            monitors.append(monitor)
        }
        // 全局点击只会收到其他应用里的点击：展开时点别处就收起。
        if let monitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown], handler: { [weak self] _ in
            MainActor.assumeIsolated { self?.clickedElsewhere() }
        }) {
            monitors.append(monitor)
        }
        // 监听修饰键变化，支持按住快捷键临时鼠标穿透。
        if let monitor = NSEvent.addGlobalMonitorForEvents(matching: .flagsChanged, handler: { [weak self] _ in
            MainActor.assumeIsolated { self?.updateModifierPassthrough() }
        }) {
            monitors.append(monitor)
        }
        if let monitor = NSEvent.addLocalMonitorForEvents(matching: .flagsChanged, handler: { [weak self] event in
            MainActor.assumeIsolated { self?.updateModifierPassthrough() }
            return event
        }) {
            monitors.append(monitor)
        }
        // 展开时响应滚轮翻页（水平全岛响应；垂直只在顶栏和底部切页栏响应，不抢占列表滚动）。
        if let monitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel, handler: { [weak self] event in
            let snapshot = ScrollSnapshot(event: event)
            let consumed = MainActor.assumeIsolated {
                self?.handleScrollWheel(snapshot) ?? false
            }
            return consumed ? nil : event
        }) {
            monitors.append(monitor)
        }
        // 小岛接收键盘输入时，Esc 收起，Command + 数字直达页面。
        if let monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown, handler: { [weak self] event in
            let windowNumber = event.windowNumber
            let keyCode = event.keyCode
            let consumed = MainActor.assumeIsolated {
                // 正在输入时 Esc 交给输入框（取消编辑），不收起小岛。
                guard let self, self.model.isOpen, !self.model.isEditing, windowNumber == self.panel.windowNumber else {
                    return false
                }
                if keyCode == 53 {
                    if self.model.isMovingIsland {
                        self.screenDrag = nil
                        self.model.setMovingIsland(false)
                        self.reposition()
                    } else {
                        self.model.setOpen(false)
                    }
                    return true
                }
                let modifiers = event.modifierFlags.intersection([.command, .option, .control, .shift])
                if modifiers.isEmpty && (keyCode == 123 || keyCode == 124) {
                    self.model.stepPage(by: keyCode == 123 ? -1 : 1)
                    return true
                }
                guard modifiers == .command,
                      let key = event.charactersIgnoringModifiers, let number = Int(key),
                      (1...9).contains(number) else { return false }
                return self.model.openPageShortcut(at: number - 1)
            }
            return consumed ? nil : event
        }) {
            monitors.append(monitor)
        }
    }

    private func installObservers() {
        let app = NotificationCenter.default
        observers.append((app, app.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.reposition() }
        }))

        let workspace = NSWorkspace.shared.notificationCenter
        observers.append((workspace, workspace.addObserver(
            forName: NSWorkspace.activeSpaceDidChangeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.panel.orderFrontRegardless()
                self?.trackPointer()
                self?.checkWindowStatus()
            }
            // 切换到全屏桌面有一段动画，结束后再确认一次。
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
                MainActor.assumeIsolated { self?.checkWindowStatus() }
            }
        }))
        observers.append((workspace, workspace.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.checkWindowStatus() }
        }))
        observers.append((workspace, workspace.addObserver(
            forName: NSWorkspace.didWakeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.reposition() }
        }))

        // @Published 在赋值前发出，推迟到下一轮再读新值。
        model.$geometry
            .dropFirst()
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.placePanel() }
            .store(in: &cancellables)

        // 外接屏胶囊换位置、开关像素偏移、改停靠边后重新摆放窗口。
        Publishers.Merge(
            model.prefs.$pillHorizontalPosition.dropFirst().removeDuplicates().map { _ in () },
            model.prefs.$dockEdge.dropFirst().removeDuplicates().map { _ in () }
        )
        .receive(on: RunLoop.main)
        .sink { [weak self] _ in self?.placePanel() }
        .store(in: &cancellables)
        model.prefs.$oledShift
            .dropFirst()
            .removeDuplicates()
            .receive(on: RunLoop.main)
            .sink { [weak self] on in
                if !on { self?.oledStep = 0 }
                self?.placePanel()
            }
            .store(in: &cancellables)

        // 岛体大小变化（开合、提示、收起歌词行出现或消失）后，重新判断指针是否在岛上。
        Publishers.Merge4(
            model.$isOpen.map { _ in () },
            model.$peek.map { _ in () },
            model.lyrics.$collapsedLine.map { $0 != nil }.removeDuplicates().map { _ in () },
            Publishers.Merge(model.$fullscreenHidden, model.$windowOverlapsIsland)
                .map { _ in () }
        )
        .receive(on: RunLoop.main)
        .sink { [weak self] _ in self?.trackPointer() }
        .store(in: &cancellables)

        // 不同页面的高度不同，切页后岛体会伸缩；主动展开时同步赋予面板键盘焦点以响应 Esc / 方向键 / ⌘数字。
        model.$page
            .removeDuplicates()
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.trackPointer() }
            .store(in: &cancellables)
        Publishers.CombineLatest(model.$isOpen, model.$page)
            .receive(on: RunLoop.main)
            .sink { [weak self] open, _ in
                guard let self, open, self.model.openedByUser else { return }
                self.focusForShortcuts()
            }
            .store(in: &cancellables)
        model.prefs.$toggleHotKey
            .dropFirst()
            .removeDuplicates()
            .receive(on: RunLoop.main)
            .sink { [weak self] key in self?.hotKeyManager.register(key) }
            .store(in: &cancellables)
        model.prefs.$minimalHotKey
            .dropFirst()
            .removeDuplicates()
            .receive(on: RunLoop.main)
            .sink { [weak self] key in self?.hotKeyManager.registerMinimal(key) }
            .store(in: &cancellables)
        Publishers.MergeMany([
            model.prefs.$mousePassthrough.removeDuplicates().map { _ in () }.eraseToAnyPublisher(),
            model.prefs.$passthroughModifier.removeDuplicates().map { _ in () }.eraseToAnyPublisher(),
            model.prefs.$minimalHoverExpand.removeDuplicates().map { _ in () }.eraseToAnyPublisher(),
            model.prefs.$clickToExpand.removeDuplicates().map { _ in () }.eraseToAnyPublisher(),
        ])
        .receive(on: RunLoop.main)
        .sink { [weak self] _ in self?.trackPointer() }
        .store(in: &cancellables)

        // 未读或收起翅膀条件变化时翅膀会伸缩，也要重新判断指针区域。
        Publishers.MergeMany([
            model.unread.$items.map { $0.isEmpty }.removeDuplicates().map { _ in () }.eraseToAnyPublisher(),
            model.prefs.$showCollapsedWings.removeDuplicates().map { _ in () }.eraseToAnyPublisher(),
            model.prefs.$showMusicWings.removeDuplicates().map { _ in () }.eraseToAnyPublisher(),
            model.prefs.$showUnreadWings.removeDuplicates().map { _ in () }.eraseToAnyPublisher(),
            model.prefs.$residentItems.removeDuplicates().map { _ in () }.eraseToAnyPublisher(),
            model.prefs.$minimalIsland.removeDuplicates().map { _ in () }.eraseToAnyPublisher(),
            model.prefs.$islandOutline.removeDuplicates().map { _ in () }.eraseToAnyPublisher(),
            model.prefs.$clockSeconds.removeDuplicates().map { _ in () }.eraseToAnyPublisher(),
            model.prefs.$clockPeriod.removeDuplicates().map { _ in () }.eraseToAnyPublisher(),
            model.prefs.$clock12h.removeDuplicates().map { _ in () }.eraseToAnyPublisher(),
            model.prefs.$dockEdge.removeDuplicates().map { _ in () }.eraseToAnyPublisher(),
            model.prefs.$skin.removeDuplicates().map { _ in () }.eraseToAnyPublisher(),
            model.prefs.$residentBluetooth.removeDuplicates().map { _ in () }.eraseToAnyPublisher(),
            model.weather.$snapshot.map { $0 == nil }.removeDuplicates().map { _ in () }.eraseToAnyPublisher(),
            model.bluetooth.$connected.map { $0.count }.removeDuplicates().map { _ in () }.eraseToAnyPublisher(),
            model.prefs.$wingDirection.removeDuplicates().map { _ in () }.eraseToAnyPublisher(),
            model.prefs.$collapsedLyricsPlacement.removeDuplicates().map { _ in () }.eraseToAnyPublisher(),
            model.prefs.$islandSizePercent.removeDuplicates().map { _ in () }.eraseToAnyPublisher(),
            model.performance.$latest.map { $0 != nil }.removeDuplicates().map { _ in () }.eraseToAnyPublisher(),
            model.quota.$snapshots.map { $0.isEmpty }.removeDuplicates().map { _ in () }.eraseToAnyPublisher(),
        ])
        .receive(on: RunLoop.main)
        .sink { [weak self] _ in self?.trackPointer() }
        .store(in: &cancellables)

        model.prefs.$avoidOverlappingWindows
            .dropFirst()
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.checkWindowStatus() }
            .store(in: &cancellables)

        model.prefs.$hideFromCapture
            .receive(on: RunLoop.main)
            .sink { [weak self] hide in self?.applyCaptureSetting(hide) }
            .store(in: &cancellables)
    }

    private var lastMouse = CGPoint(x: -1, y: -1)
    private var temporaryPassthrough = false
    private var followScreenWork: DispatchWorkItem?
    private var pendingScreenID: UInt32 = 0

    private func updateModifierPassthrough() {
        let shouldPass: Bool
        if let flag = model.prefs.passthroughModifier.flag {
            shouldPass = NSEvent.modifierFlags.contains(flag)
        } else {
            shouldPass = false
        }
        if shouldPass != temporaryPassthrough {
            temporaryPassthrough = shouldPass
            trackPointer()
        }
    }

    private func scheduleFollowMouseScreen(ifNeededAt mouse: CGPoint) {
        guard model.prefs.displayMode == .followMouse,
              !model.isOpen,
              !model.isMovingIsland,
              !IslandModel.menuOpen,
              let screen = ScreenLocator.screen(containing: mouse) else {
            followScreenWork?.cancel()
            followScreenWork = nil
            pendingScreenID = 0
            return
        }
        let targetID = ScreenLocator.screenID(screen)
        let currentID = ScreenLocator.screen(containing: CGPoint(x: panel.frame.midX, y: panel.frame.midY)).map(ScreenLocator.screenID) ?? 0
        guard targetID != currentID else {
            followScreenWork?.cancel()
            followScreenWork = nil
            pendingScreenID = 0
            return
        }
        guard targetID != pendingScreenID else { return }
        followScreenWork?.cancel()
        pendingScreenID = targetID
        let work = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated {
                guard let self,
                      self.model.prefs.displayMode == .followMouse,
                      !self.model.isOpen,
                      !self.model.isMovingIsland,
                      !IslandModel.menuOpen else { return }
                self.reposition()
            }
        }
        followScreenWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3, execute: work)
    }

    private func trackPointer() {
        guard !model.isMovingIsland else { return }
        let mouse = NSEvent.mouseLocation
        let moved = mouse != lastMouse
        lastMouse = mouse
        scheduleFollowMouseScreen(ifNeededAt: mouse)

        let passthrough = (model.prefs.mousePassthrough || temporaryPassthrough) && !model.isDraggingFiles
        if passthrough {
            if !panel.ignoresMouseEvents {
                panel.ignoresMouseEvents = true
            }
            model.pointer(inside: false, overNotch: false, moved: false)
            model.fluidPointer.update(nil)
            return
        }

        let frame = panel.frame
        // 点开后指针进了展开的岛，点开前收起的那块就不再算在岛上。
        if model.hasTapAnchor && model.isOpen && model.hitRect(canvas: frame, includeAnchor: false).contains(mouse) {
            model.clearTapAnchor()
        }
        let inside = model.hitRect(canvas: frame).contains(mouse)
        // 岛在静止的指针下面缩小时，先别让鼠标穿透（否则正在点的按钮会突然点到下面的应用）。
        if panel.ignoresMouseEvents == inside && (inside || moved || !model.isOpen) {
            panel.ignoresMouseEvents = !inside
        }
        model.pointer(inside: inside, overNotch: inside && model.hoverOpenRect(canvas: frame).contains(mouse), moved: moved)
        updateFluidGlow(mouse: mouse, frame: frame, inside: inside)
    }

    /// 悬浮云 / 液态玻璃 / 虹彩光浪皮肤：把鼠标位置换算成岛体局部坐标（左上角为原点），交给动态光影层。其他皮肤不更新，免得白白重画。
    private func updateFluidGlow(mouse: CGPoint, frame: CGRect, inside: Bool) {
        guard model.prefs.skin.tracksPointer, inside else {
            model.fluidPointer.update(nil)
            return
        }
        let m = model.metrics
        let left = frame.midX + m.centerOffsetX - m.shapeWidth / 2
        let localY = model.dockMirrored ? (m.bodySize.height - (mouse.y - frame.minY)) : (frame.maxY - m.topInset - mouse.y)
        model.fluidPointer.update(CGPoint(x: mouse.x - left, y: localY))
    }

    private func clickedElsewhere() {
        guard model.isOpen, !model.staysOpen, !IslandModel.menuOpen else { return }
        if !model.hitRect(canvas: panel.frame).contains(NSEvent.mouseLocation) {
            model.setOpen(false)
        }
    }

    private func handleScrollWheel(_ event: ScrollSnapshot) -> Bool {
        guard model.isOpen, event.windowNumber == panel.windowNumber else { return false }
        if event.isMomentum || event.ended {
            scrollAccumulatorX = 0
            scrollAccumulatorY = 0
            return false
        }

        let m = model.metrics
        let point = event.locationInWindow
        let halfW = m.bodySize.width / 2
        let topY = model.dockMirrored ? m.bodySize.height : (Layout.canvas.height - m.topInset)
        let bottomY = model.dockMirrored ? 0 : topY - m.bodySize.height
        guard abs(point.x - (Layout.canvas.width / 2 + m.centerOffsetX)) <= halfW,
              point.y >= bottomY, point.y <= topY else { return false }

        let dx = event.deltaX
        let dy = event.deltaY
        let now = Date()

        // 水平滚动：整个展开岛体均可触发左右切页。
        if abs(dx) > abs(dy) {
            guard now.timeIntervalSince(lastWheelPageSwitch) >= 0.28 else { return true }
            let threshold: CGFloat = event.precise ? 28 : 1
            scrollAccumulatorX += dx
            if abs(scrollAccumulatorX) >= threshold {
                let delta = scrollAccumulatorX < 0 ? 1 : -1
                scrollAccumulatorX = 0
                scrollAccumulatorY = 0
                lastWheelPageSwitch = now
                model.stepPage(by: delta)
            }
            return true
        }

        // 垂直滚动：只在顶部栏与底部页面切换条区域触发切页，避免影响中间内容区列表滚动。
        let inHeader = point.y >= topY - m.band - 4
        let inPageBar = point.y <= bottomY + Layout.pageBarHeight + Layout.pageBarBottom + 6
        guard inHeader || inPageBar else {
            scrollAccumulatorY = 0
            return false
        }
        guard now.timeIntervalSince(lastWheelPageSwitch) >= 0.28 else { return true }
        let normalizedY = event.inverted ? -dy : dy
        let threshold: CGFloat = event.precise ? 24 : 1
        scrollAccumulatorY += normalizedY
        if abs(scrollAccumulatorY) >= threshold {
            let delta = scrollAccumulatorY < 0 ? 1 : -1
            scrollAccumulatorX = 0
            scrollAccumulatorY = 0
            lastWheelPageSwitch = now
            model.stepPage(by: delta)
        }
        return true
    }
}

private struct ScrollSnapshot: Sendable {
    var windowNumber: Int
    var locationInWindow: CGPoint
    var deltaX: CGFloat
    var deltaY: CGFloat
    var precise: Bool
    var inverted: Bool
    var isMomentum: Bool
    var ended: Bool

    init(event: NSEvent) {
        windowNumber = event.windowNumber
        locationInWindow = event.locationInWindow
        deltaX = event.scrollingDeltaX
        deltaY = event.scrollingDeltaY
        precise = event.hasPreciseScrollingDeltas
        inverted = event.isDirectionInvertedFromDevice
        isMomentum = !event.momentumPhase.isEmpty
        ended = event.phase.contains(.ended) || event.phase.contains(.cancelled)
    }
}
