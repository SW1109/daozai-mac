import AppKit
import Combine
import SwiftUI

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuItemValidation, NSMenuDelegate {
    // 在启动回调里创建，避免 NSObject 初始化器与主线程隔离之间的冲突。
    private var model: IslandModel!
    private var island: IslandWindowController?
    private var statusItem: NSStatusItem?
    private let pageShortcuts = NSMenu(title: "直达功能页")
    private var settingsWindow: NSWindow?
    private var mailReader: MailReaderWindow?
    private var settingsAppearanceObserver: AnyCancellable?
    private let settingsNavigation = SettingsNavigation()
    private var mailForm: MailAccountForm?
    private var openSettingsObserver: NSObjectProtocol?
    private var anotherLaunchObserver: NSObjectProtocol?
    private var signalSources: [DispatchSourceSignal] = []
    private var mouseScrollService: MouseScrollService?

    func applicationDidFinishLaunching(_ notification: Notification) {
        let model = IslandModel()
        self.model = model
        model.start()
        mailReader = MailReaderWindow(mail: model.mail, codes: model.codes, calendar: model.calendar)
        let controller = IslandWindowController(model: model)
        controller.start()
        island = controller
        let mouseScrollService = MouseScrollService()
        mouseScrollService.bind(to: model.prefs)
        self.mouseScrollService = mouseScrollService
        installStatusItem()
        installMainMenu()
        installSignalHandlers()

        // 又启动了一个岛仔：它会自己退出，这里提示一下。
        anotherLaunchObserver = DistributedNotificationCenter.default().addObserver(
            forName: SingleInstance.anotherLaunch, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.model.announceRunning() }
        }

        // 小岛里的「设置邮箱和短信」等按钮。
        openSettingsObserver = NotificationCenter.default.addObserver(forName: .daozaiOpenSettings, object: nil, queue: .main) { [weak self] note in
            let tab = (note.object as? String).flatMap(SettingsNavigation.Tab.init(rawValue:))
            MainActor.assumeIsolated {
                if let tab { self?.settingsNavigation.tab = tab }
                self?.model.setOpen(false)
                self?.openSettings()
            }
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        island?.stop()
        mouseScrollService?.stop()
        model?.stop()
        if let anotherLaunchObserver {
            DistributedNotificationCenter.default().removeObserver(anotherLaunchObserver)
        }
    }

    /// 在「访达」里再次双击已经在运行的岛仔。
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        model?.announceRunning()
        return false
    }

    /// Ctrl+C（make run）和 kill / make install 发来的结束信号：走正常退出流程，
    /// 这样读取播放信息的 perl 子进程、邮箱连接都会被关掉，不会留下孤儿进程。
    private func installSignalHandlers() {
        for number in [SIGINT, SIGTERM, SIGHUP] {
            signal(number, SIG_IGN)
            let source = DispatchSource.makeSignalSource(signal: number, queue: .main)
            source.setEventHandler {
                MainActor.assumeIsolated { NSApp.terminate(nil) }
            }
            source.resume()
            signalSources.append(source)
        }
    }

    // MARK: - 主菜单（补齐设置窗与系统输入框的标准编辑快捷键）

    private func installMainMenu() {
        let mainMenu = NSMenu()

        let appRoot = NSMenuItem()
        let appMenu = NSMenu()
        appMenu.addItem(menuItem("关闭窗口", #selector(NSWindow.performClose(_:)), key: "w"))
        appMenu.addItem(.separator())
        appMenu.addItem(menuItem("退出岛仔", #selector(quit), key: "q"))
        appRoot.submenu = appMenu
        mainMenu.addItem(appRoot)

        let editRoot = NSMenuItem()
        let editMenu = NSMenu(title: "编辑")
        editMenu.addItem(withTitle: "撤销", action: Selector(("undo:")), keyEquivalent: "z")
        let redo = NSMenuItem(title: "重做", action: Selector(("redo:")), keyEquivalent: "Z")
        redo.keyEquivalentModifierMask = [.command, .shift]
        editMenu.addItem(redo)
        editMenu.addItem(.separator())
        editMenu.addItem(withTitle: "剪切", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        editMenu.addItem(withTitle: "拷贝", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        editMenu.addItem(withTitle: "粘贴", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        editMenu.addItem(withTitle: "全选", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editRoot.submenu = editMenu
        mainMenu.addItem(editRoot)

        NSApp.mainMenu = mainMenu
    }

    // MARK: - 菜单栏图标

    private func installStatusItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        if let button = item.button {
            let image = NSImage(systemSymbolName: "capsule.fill", accessibilityDescription: "岛仔")
            image?.isTemplate = true
            button.image = image
            button.toolTip = "岛仔"
        }

        let menu = NSMenu()
        menu.delegate = self
        menu.addItem(menuItem("展开 / 收起小岛", #selector(toggleIsland)))
        let pages = NSMenuItem(title: pageShortcuts.title, action: nil, keyEquivalent: "")
        pages.submenu = pageShortcuts
        menu.addItem(pages)
        let avoidance = NSMenuItem(title: "窗口避让", action: nil, keyEquivalent: "")
        let avoidanceMenu = NSMenu(title: avoidance.title)
        avoidanceMenu.addItem(menuItem("全屏时避让", #selector(toggleFullscreenAvoidance)))
        avoidanceMenu.addItem(menuItem("窗口重叠时避让", #selector(toggleWindowAvoidance)))
        avoidance.submenu = avoidanceMenu
        menu.addItem(avoidance)
        menu.addItem(menuItem("收起时显示两侧翅膀", #selector(toggleCollapsedWings)))
        menu.addItem(menuItem("鼠标穿透", #selector(toggleMousePassthrough)))
        menu.addItem(menuItem("设置…", #selector(openSettings), key: ","))
        menu.addItem(.separator())
        menu.addItem(menuItem("退出岛仔", #selector(quit), key: "q"))
        item.menu = menu
        statusItem = item
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        pageShortcuts.removeAllItems()
        for page in model.prefs.enabledPages {
            let item = menuItem(page.title, #selector(openPageShortcut(_:)))
            item.representedObject = page.rawValue
            item.image = NSImage(systemSymbolName: page.symbol, accessibilityDescription: nil)
            item.state = model.isOpen && model.page == page ? .on : .off
            pageShortcuts.addItem(item)
        }
    }

    @objc private func openPageShortcut(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String, let page = IslandPage(rawValue: raw),
              let index = model.prefs.enabledPages.firstIndex(of: page) else { return }
        if model.openPageShortcut(at: index) {
            island?.focusForShortcuts()
        }
    }

    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        if menuItem.action == #selector(toggleCollapsedWings) {
            menuItem.state = model.prefs.showCollapsedWings ? .on : .off
        } else if menuItem.action == #selector(toggleMousePassthrough) {
            menuItem.state = model.prefs.mousePassthrough ? .on : .off
        } else if menuItem.action == #selector(toggleFullscreenAvoidance) {
            menuItem.state = model.prefs.hideInFullscreen ? .on : .off
        } else if menuItem.action == #selector(toggleWindowAvoidance) {
            menuItem.state = model.prefs.avoidOverlappingWindows ? .on : .off
        }
        return true
    }

    private func menuItem(_ title: String, _ action: Selector, key: String = "") -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
        item.target = self
        return item
    }

    @objc private func toggleIsland() {
        model.setOpen(!model.isOpen, requested: true)
        if model.isOpen { island?.focusForShortcuts() }
    }

    @objc private func toggleCollapsedWings() {
        model.prefs.showCollapsedWings.toggle()
    }

    @objc private func toggleMousePassthrough() {
        model.prefs.mousePassthrough.toggle()
    }

    @objc private func toggleFullscreenAvoidance() {
        model.prefs.hideInFullscreen.toggle()
    }

    @objc private func toggleWindowAvoidance() {
        model.prefs.avoidOverlappingWindows.toggle()
    }

    @objc private func openSettings() {
        if settingsWindow == nil {
            let form = MailAccountForm(mail: model.mail)
            mailForm = form
            let host = NSHostingController(rootView: SettingsView(
                navigation: settingsNavigation,
                model: model,
                loginItem: LoginItemState(),
                mailForm: form,
                citySearch: WeatherCitySearch(),
                qweatherForm: QWeatherForm(),
                quotaForm: QuotaAddForm(service: model.quota),
                quotaScan: QuotaScanState(),
                quotaEdit: QuotaEditState(),
                screenList: ScreenListState(),
                todoEditor: TodoEditor(store: model.todos)
            ))
            // 窗口大小由窗口决定，SwiftUI 只提供最小尺寸。
            host.sizingOptions = [.minSize]
            let window = NSWindow(contentViewController: host)
            window.title = "岛仔设置"
            // 侧栏一直铺到窗口顶部，红绿灯浮在侧栏上（和「系统设置」一样）。
            window.styleMask = [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView]
            window.titlebarAppearsTransparent = true
            window.titleVisibility = .hidden
            window.isReleasedWhenClosed = false
            window.setContentSize(NSSize(width: 780, height: 600))
            window.contentMinSize = NSSize(width: 680, height: 500)
            window.setFrameAutosaveName("DaozaiSettings")
            if window.frame.origin == .zero { window.center() }
            window.appearance = model.prefs.settingsAppearance.appearance
            settingsAppearanceObserver = model.prefs.$settingsAppearance
                .removeDuplicates()
                .receive(on: RunLoop.main)
                .sink { [weak window] value in window?.appearance = value.appearance }
            settingsWindow = window
        }
        NSApp.activate()
        settingsWindow?.makeKeyAndOrderFront(nil)
    }

    @objc private func quit() {
        NSApp.terminate(nil)
    }
}
