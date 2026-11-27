import AppKit
import CoreGraphics

/// 判断前台应用是否在小岛所在的屏幕上全屏（原生全屏、浏览器里的视频全屏、全屏游戏）。
///
/// 两个依据：
/// 1. 系统的演示选项 `currentSystemPresentationOptions`：反映当前前台应用的设置，全屏时带 `.fullScreen`；
/// 2. 前台应用窗口的位置（窗口列表只读坐标，不读窗口标题，不需要录屏权限）：
///    窗口盖住整块屏幕，或者（带刘海的屏幕上）从刘海下沿一直铺到底。
///
/// 只靠窗口位置会把「最大化但没全屏」的窗口也算进去，所以刘海下沿那种情况要同时满足演示选项。
@MainActor
enum FullscreenDetector {
    static func isFrontmostFullscreen(on screen: NSScreen) -> Bool {
        guard let app = NSWorkspace.shared.frontmostApplication else { return false }
        let pid = app.processIdentifier
        if pid == ProcessInfo.processInfo.processIdentifier { return false }

        let options = NSApp.currentSystemPresentationOptions
        let systemFullscreen = options.contains(.fullScreen) || options.contains(.autoHideMenuBar)

        switch coverage(of: pid, on: screen) {
        case .wholeScreen:
            return true
        case .belowTopEdge:
            return systemFullscreen
        case .none:
            // 只有一块屏幕时，演示选项本身就足够说明问题（有些全屏游戏的窗口坐标比较怪）。
            return options.contains(.fullScreen) && NSScreen.screens.count == 1
        }
    }

    enum Coverage {
        case none
        /// 窗口盖住整块屏幕，包括菜单栏所在的顶部。普通窗口做不到，一定是全屏。
        case wholeScreen
        /// 窗口从屏幕顶部附近（刘海或菜单栏下沿）一直铺到底，左右贴边。
        case belowTopEdge
    }

    static func coverage(of pid: pid_t, on screen: NSScreen) -> Coverage {
        guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else {
            return .none
        }
        // 窗口列表用的坐标原点在主屏左上角、y 向下；NSScreen 的原点在主屏左下角、y 向上。
        let primaryHeight = NSScreen.screens.first?.frame.height ?? screen.frame.height
        let frame = screen.frame
        let target = CGRect(x: frame.minX, y: primaryHeight - frame.maxY, width: frame.width, height: frame.height)
        let tolerance: CGFloat = 2

        var result = Coverage.none
        for window in list {
            guard (window[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value == pid,
                  (window[kCGWindowLayer as String] as? NSNumber)?.intValue == 0,
                  let dictionary = window[kCGWindowBounds as String] as? NSDictionary,
                  let bounds = CGRect(dictionaryRepresentation: dictionary as CFDictionary) else { continue }
            let sides = abs(bounds.minX - target.minX) < tolerance
                && abs(bounds.width - target.width) < tolerance
                && abs(bounds.maxY - target.maxY) < tolerance
            guard sides else { continue }
            let top = bounds.minY - target.minY
            if abs(top) < tolerance { return .wholeScreen }
            if top > 0 && top <= 44 { result = .belowTopEdge }
        }
        return result
    }
}
