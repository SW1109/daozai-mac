import AppKit

/// 屏幕顶部的硬件挖孔类型。
enum ScreenCutout: Equatable {
    /// 无硬件挖孔（外接屏、无刘海机型）。
    case none
    /// 传统贴顶刘海屏（宽约 179–210pt，紧贴屏幕上沿）。
    case notch
    /// 新款悬浮药丸屏（宽约 59pt，悬空在屏幕上沿下方）。
    case pill
}

/// 小岛所在屏幕的几何信息。坐标为 AppKit 全局坐标（原点在主屏左下角，y 向上）。
struct IslandGeometry: Equatable {
    var screenFrame: CGRect
    /// 屏幕顶部硬件挖孔类型（无挖孔 / 传统刘海 / 悬浮药丸）。
    var cutout: ScreenCutout
    /// 刘海或药丸基准尺寸；无挖孔时是模拟胶囊的尺寸，高度跟随菜单栏。
    var notchSize: CGSize
    /// 岛体顶部距离屏幕最上沿的悬空距离（传统刘海与无挖孔为 0，药丸屏约 7.5pt）。
    var topInset: CGFloat = 0
    var screenName: String

    /// 是否是传统贴顶刘海屏。
    var hasNotch: Bool { cutout == .notch }
    /// 是否是新款悬浮药丸屏。
    var hasPill: Bool { cutout == .pill }
    /// 是否存在物理摄像头挖孔（刘海或药丸）。
    var hasHardwareCutout: Bool { cutout != .none }

    /// 没有挖孔时的胶囊尺寸（岛仔收起药丸 BAR_W = 163，这里放宽到能并排显示时间）。
    static let pillSize = CGSize(width: 180, height: 30)

    @MainActor
    static var fallback: IslandGeometry {
        IslandGeometry(
            screenFrame: NSScreen.screens.first?.frame ?? CGRect(x: 0, y: 0, width: 1440, height: 900),
            cutout: .none,
            notchSize: pillSize,
            topInset: 0,
            screenName: ""
        )
    }
}

struct ScreenChoice: Identifiable, Equatable {
    var id: UInt32
    var name: String
    var cutout: ScreenCutout
    var summary: String

    var hasNotch: Bool { cutout != .none }
}

/// NSScreen 属于 AppKit 主线程类型，统一在主线程读取。
@MainActor
enum ScreenLocator {
    static func screenID(_ screen: NSScreen) -> UInt32 {
        (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value ?? 0
    }

    /// 根据顶部安全区与左右可用区空隙宽度判断挖孔类型：
    /// - 传统刘海屏宽约 179–210pt（>= 120pt）
    /// - 新款药丸屏宽约 59pt（30..<120pt）
    static func cutoutKind(safeTop: CGFloat, gapWidth: CGFloat) -> ScreenCutout {
        guard safeTop > 0 else { return .none }
        if gapWidth >= 120 { return .notch }
        if gapWidth > 30 { return .pill }
        return .none
    }

    static func cutout(of screen: NSScreen) -> ScreenCutout {
        guard screen.safeAreaInsets.top > 0,
              let left = screen.auxiliaryTopLeftArea,
              let right = screen.auxiliaryTopRightArea else {
            return .none
        }
        return cutoutKind(safeTop: screen.safeAreaInsets.top, gapWidth: right.minX - left.maxX)
    }

    static func hasNotch(_ screen: NSScreen) -> Bool {
        cutout(of: screen) != .none
    }

    static func availableScreens() -> [ScreenChoice] {
        NSScreen.screens.map { screen in
            let id = screenID(screen)
            let kind = cutout(of: screen)
            let width = Int(screen.frame.width.rounded())
            let height = Int(screen.frame.height.rounded())
            let tag: String
            switch kind {
            case .notch: tag = "刘海屏"
            case .pill: tag = "药丸屏"
            case .none: tag = screen == NSScreen.screens.first ? "主显示器" : "外接屏"
            }
            return ScreenChoice(id: id, name: screen.localizedName, cutout: kind, summary: "\(screen.localizedName)（\(width)×\(height) · \(tag)）")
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

    /// 计算药丸屏的悬浮几何参数（方案 A：严格贴合物理药丸边界，不超出上下左右边缘）。
    /// 实测 OLED 药丸屏（如 Mac17,12）：safeAreaInsets.top = 40pt、物理药丸 59×32.5pt、距顶 7.5~7.8pt，
    /// 默认按 59×32.5pt、距顶 7.5pt（覆盖 7.5~40.0pt）对齐，支持用户按 0.5pt 步进微调。
    static func pillMetrics(
        safeTop: CGFloat,
        gapWidth: CGFloat,
        topInsetOffset: CGFloat = 0,
        widthOffset: CGFloat = 0,
        heightOffset: CGFloat = 0
    ) -> (size: CGSize, topInset: CGFloat) {
        let rawHeight = min(max(safeTop - 8, 28), 34)
        let baseHeight = rawHeight + 0.5
        let baseTopInset = max(0, safeTop - rawHeight - 0.5)
        let baseWidth = gapWidth.rounded()

        let topInset = min(max((baseTopInset + topInsetOffset) * 2, 0).rounded() / 2, 24)
        let width = min(max((baseWidth + widthOffset) * 2, 88).rounded() / 2, 220)
        let height = min(max((baseHeight + heightOffset) * 2, 48).rounded() / 2, 46)
        return (CGSize(width: width, height: height), topInset)
    }

    /// 刘海/药丸宽度 = 右侧可用区左边缘 − 左侧可用区右边缘；高度基于顶部安全区与菜单栏。
    /// 不同机型挖孔尺寸不同，必须实时读取，不能写死。
    static func geometry(
        for screen: NSScreen,
        pillTopInsetOffset: CGFloat = 0,
        pillWidthOffset: CGFloat = 0,
        pillHeightOffset: CGFloat = 0
    ) -> IslandGeometry {
        let frame = screen.frame
        let safeTop = screen.safeAreaInsets.top
        if safeTop > 0,
           let left = screen.auxiliaryTopLeftArea,
           let right = screen.auxiliaryTopRightArea {
            let gapWidth = right.minX - left.maxX
            switch cutoutKind(safeTop: safeTop, gapWidth: gapWidth) {
            case .notch:
                // 传统刘海屏：高度取物理安全区与菜单栏高度的较大值（如 16 寸屏安全区 38pt、菜单栏 40pt），避免展开内容贴到或钻进黑刘海。
                let menuBar = frame.maxY - screen.visibleFrame.maxY
                let bandHeight = max(safeTop, menuBar >= 20 ? min(menuBar, 44) : safeTop)
                return IslandGeometry(
                    screenFrame: frame,
                    cutout: .notch,
                    notchSize: CGSize(width: gapWidth.rounded(), height: bandHeight.rounded(.up)),
                    topInset: 0,
                    screenName: screen.localizedName
                )
            case .pill:
                let pill = pillMetrics(
                    safeTop: safeTop,
                    gapWidth: gapWidth,
                    topInsetOffset: pillTopInsetOffset,
                    widthOffset: pillWidthOffset,
                    heightOffset: pillHeightOffset
                )
                return IslandGeometry(
                    screenFrame: frame,
                    cutout: .pill,
                    notchSize: pill.size,
                    topInset: pill.topInset,
                    screenName: screen.localizedName
                )
            case .none:
                break
            }
        }
        // 外接屏或无挖孔机型：退回胶囊，高度贴合菜单栏（菜单栏自动隐藏时用默认高度）。
        let menuBar = frame.maxY - screen.visibleFrame.maxY
        let height = menuBar >= 20 ? min(menuBar, 32) : IslandGeometry.pillSize.height
        return IslandGeometry(
            screenFrame: frame,
            cutout: .none,
            notchSize: CGSize(width: IslandGeometry.pillSize.width, height: height),
            topInset: 0,
            screenName: screen.localizedName
        )
    }
}
