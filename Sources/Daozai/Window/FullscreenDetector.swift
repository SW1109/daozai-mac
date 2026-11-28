import AppKit
import CoreGraphics

/// 只读前台窗口的坐标，用于全屏和普通窗口避让。
///
/// 两个依据：
/// 1. 系统的演示选项 `currentSystemPresentationOptions`：反映当前前台应用的设置，全屏时带 `.fullScreen`；
/// 2. 前台应用窗口的位置（窗口列表只读坐标，不读窗口标题，不需要录屏权限）：
///    窗口盖住整块屏幕，或者（带刘海的屏幕上）从刘海下沿一直铺到底。
///
/// 只靠窗口位置会把「最大化但没全屏」的窗口也算进去，所以刘海下沿那种情况要同时满足演示选项。
@MainActor
enum FullscreenDetector {
    static func status(on screen: NSScreen, avoidanceArea: CGRect?) -> (fullscreen: Bool, overlap: Bool) {
        guard let app = NSWorkspace.shared.frontmostApplication,
              app.processIdentifier != ProcessInfo.processInfo.processIdentifier else { return (false, false) }

        let options = NSApp.currentSystemPresentationOptions
        let systemFullscreen = options.contains(.fullScreen) || options.contains(.autoHideMenuBar)
        let primaryHeight = NSScreen.screens.first?.frame.height ?? screen.frame.height
        let windows = bounds(of: app.processIdentifier, primaryHeight: primaryHeight)

        switch coverage(windows, in: screen.frame) {
        case .wholeScreen: return (true, false)
        case .belowTopEdge where systemFullscreen: return (true, false)
        case .none where options.contains(.fullScreen) && NSScreen.screens.count == 1: return (true, false)
        default: break
        }
        let overlap = avoidanceArea.map { area in
            windows.contains { overlaps($0.intersection(screen.frame), area: area) }
        } ?? false
        return (false, overlap)
    }

    enum Coverage {
        case none, wholeScreen, belowTopEdge
    }

    private static func bounds(of pid: pid_t, primaryHeight: CGFloat) -> [CGRect] {
        let options: CGWindowListOption = [.optionOnScreenOnly, .excludeDesktopElements]
        guard let list = CGWindowListCopyWindowInfo(options, kCGNullWindowID) as? [[String: Any]] else { return [] }
        return list.compactMap { window in
            guard (window[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value == pid,
                  (window[kCGWindowLayer as String] as? NSNumber)?.intValue == 0,
                  (window[kCGWindowAlpha as String] as? NSNumber)?.doubleValue != 0,
                  let dictionary = window[kCGWindowBounds as String] as? NSDictionary,
                  let bounds = CGRect(dictionaryRepresentation: dictionary as CFDictionary) else { return nil }
            // Core Graphics 向下为正，转换后与 NSScreen、岛体使用同一坐标系。
            return CGRect(x: bounds.minX, y: primaryHeight - bounds.maxY, width: bounds.width, height: bounds.height)
        }
    }

    static func coverage(_ windows: [CGRect], in screen: CGRect) -> Coverage {
        var result = Coverage.none
        for bounds in windows {
            let tolerance: CGFloat = 2
            guard abs(bounds.minX - screen.minX) < tolerance,
                  abs(bounds.width - screen.width) < tolerance,
                  abs(bounds.minY - screen.minY) < tolerance else { continue }
            let top = screen.maxY - bounds.maxY
            if abs(top) < tolerance { return .wholeScreen }
            if top > 0 && top <= 44 { result = .belowTopEdge }
        }
        return result
    }

    static func overlaps(_ window: CGRect, area: CGRect) -> Bool {
        let intersection = window.intersection(area)
        // 窗口只蹭到边缘时保留小岛，避免窗口移动几像素就反复切换。
        return !intersection.isNull && intersection.width >= 48 && intersection.height >= 24
    }
}
