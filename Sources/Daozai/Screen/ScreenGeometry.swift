import AppKit

/// 小岛所在屏幕的几何信息。坐标为 AppKit 全局坐标（原点在主屏左下角，y 向上）。
struct IslandGeometry: Equatable {
    var screenFrame: CGRect
    /// 是否是带摄像头刘海的屏幕。
    var hasNotch: Bool
    /// 刘海尺寸；没有刘海时是模拟胶囊的尺寸，高度跟随菜单栏。
    var notchSize: CGSize
    var screenName: String

    /// 没有刘海时的胶囊尺寸（岛仔收起药丸 BAR_W = 163，这里放宽到能并排显示时间）。
    static let pillSize = CGSize(width: 180, height: 30)

    @MainActor
    static var fallback: IslandGeometry {
        IslandGeometry(
            screenFrame: NSScreen.screens.first?.frame ?? CGRect(x: 0, y: 0, width: 1440, height: 900),
            hasNotch: false,
            notchSize: pillSize,
            screenName: ""
        )
    }
}

struct ScreenChoice: Identifiable, Equatable {
    var id: UInt32
    var name: String
    var hasNotch: Bool
    var summary: String
}

/// NSScreen 属于 AppKit 主线程类型，统一在主线程读取。
@MainActor
enum ScreenLocator {
    static func screenID(_ screen: NSScreen) -> UInt32 {
        (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value ?? 0
    }

    static func hasNotch(_ screen: NSScreen) -> Bool {
        screen.safeAreaInsets.top > 0
            && screen.auxiliaryTopLeftArea != nil
            && screen.auxiliaryTopRightArea != nil
    }

    static func availableScreens() -> [ScreenChoice] {
        NSScreen.screens.map { screen in
            let id = screenID(screen)
            let notch = hasNotch(screen)
            let width = Int(screen.frame.width.rounded())
            let height = Int(screen.frame.height.rounded())
            let tag = notch ? "刘海屏" : (screen == NSScreen.screens.first ? "主显示器" : "外接屏")
            return ScreenChoice(id: id, name: screen.localizedName, hasNotch: notch, summary: "\(screen.localizedName)（\(width)×\(height) · \(tag)）")
        }
    }

    static func screen(containing point: CGPoint) -> NSScreen? {
        NSScreen.screens.first { $0.frame.contains(point) }
    }

    static func screen(for mode: DisplayMode, preferredID: UInt32 = 0, preferredName: String = "") -> NSScreen? {
        let screens = NSScreen.screens
        switch mode {
        case .notchFirst:
            return screens.first(where: { hasNotch($0) }) ?? screens.first
        case .primary:
            return screens.first
        case .followMouse:
            return screen(containing: NSEvent.mouseLocation) ?? NSScreen.main ?? screens.first
        case .specific:
            if preferredID != 0, let matched = screens.first(where: { screenID($0) == preferredID }) {
                return matched
            }
            if !preferredName.isEmpty, let matched = screens.first(where: { $0.localizedName == preferredName }) {
                return matched
            }
            return screens.first
        }
    }

    /// 刘海宽度 = 右侧可用区左边缘 − 左侧可用区右边缘；高度 = 顶部安全区。
    /// 不同机型刘海宽度不同（13 寸约 179pt、16 寸约 185pt），必须实时读取，不能写死。
    static func geometry(for screen: NSScreen) -> IslandGeometry {
        let frame = screen.frame
        if screen.safeAreaInsets.top > 0,
           let left = screen.auxiliaryTopLeftArea,
           let right = screen.auxiliaryTopRightArea {
            let width = right.minX - left.maxX
            if width > 40 {
                // 刘海带高度取物理安全区与菜单栏高度的较大值（如 16 寸屏安全区 38pt、菜单栏 40pt），避免展开内容贴到或钻进黑刘海。
                let menuBar = frame.maxY - screen.visibleFrame.maxY
                let bandHeight = max(screen.safeAreaInsets.top, menuBar >= 20 ? min(menuBar, 44) : screen.safeAreaInsets.top)
                return IslandGeometry(
                    screenFrame: frame,
                    hasNotch: true,
                    notchSize: CGSize(width: width.rounded(), height: bandHeight.rounded(.up)),
                    screenName: screen.localizedName
                )
            }
        }
        // 外接屏或无刘海机型：退回胶囊，高度贴合菜单栏（菜单栏自动隐藏时用默认高度）。
        let menuBar = frame.maxY - screen.visibleFrame.maxY
        let height = menuBar >= 20 ? min(menuBar, 32) : IslandGeometry.pillSize.height
        return IslandGeometry(
            screenFrame: frame,
            hasNotch: false,
            notchSize: CGSize(width: IslandGeometry.pillSize.width, height: height),
            screenName: screen.localizedName
        )
    }
}
