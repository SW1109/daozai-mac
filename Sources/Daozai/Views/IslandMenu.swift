import AppKit
import SwiftUI

/// 小岛的右键菜单：打开设置（总设置 / 当前这一页的设置）、保持展开、退出。
enum IslandMenu {
    static func openSettings(for page: IslandPage?) {
        let tab = page.map { SettingsNavigation.Tab.forPage($0) } ?? .general
        NotificationCenter.default.post(name: .daozaiOpenSettings, object: tab.rawValue)
    }
}

struct IslandContextMenu: View {
    @ObservedObject var model: IslandModel
    @ObservedObject var prefs: Preferences

    var body: some View {
        Button("岛仔设置…") { IslandMenu.openSettings(for: nil) }
        Menu("直达功能页") {
            ForEach(model.prefs.enabledPages) { page in
                Button {
                    if let index = model.prefs.enabledPages.firstIndex(of: page) {
                        model.openPageShortcut(at: index)
                    }
                } label: {
                    Label(page.title, systemImage: page.symbol)
                }
            }
        }
        if model.isOpen {
            let tab = SettingsNavigation.Tab.forPage(model.page)
            if tab != .general {
                Button("「\(tab.title)」设置…") { IslandMenu.openSettings(for: model.page) }
            }
            Button(model.isPinnedOpen ? "取消保持展开" : "保持展开") { model.togglePinnedOpen() }
        }
        Menu("切换皮肤") {
            Picker("", selection: $prefs.skin) {
                ForEach(IslandSkin.allCases) { skin in
                    Text(skin.title).tag(skin)
                }
            }
            .pickerStyle(.inline)
        }
        Toggle("极简模式", isOn: $prefs.minimalIsland)
        Toggle("鼠标穿透", isOn: $prefs.mousePassthrough)
        let screens = ScreenLocator.availableScreens()
        if screens.count > 1 {
            Menu("移到显示器") {
                ForEach(screens.indices, id: \.self) { index in
                    let screen = screens[index]
                    let isCurrent = prefs.displayMode == .specific
                        && (prefs.preferredScreenID == screen.id || (!screen.name.isEmpty && prefs.preferredScreenName == screen.name))
                    Toggle(screen.name, isOn: Binding(
                        get: { isCurrent },
                        set: { on in
                            guard on else { return }
                            prefs.displayMode = .specific
                            prefs.preferredScreenID = screen.id
                            prefs.preferredScreenName = screen.name
                        }
                    ))
                }
            }
        }
        Menu("窗口避让") {
            Toggle("全屏时避让", isOn: $prefs.hideInFullscreen)
            Toggle("窗口重叠时避让", isOn: $prefs.avoidOverlappingWindows)
        }
        Divider()
        Button("退出岛仔") { NSApp.terminate(nil) }
    }
}
