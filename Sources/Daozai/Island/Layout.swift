import AppKit
import SwiftUI

/// 尺寸与动效常量。动效参数换算自岛仔 app.rs：
/// OPEN_W = (k 330, ζ 0.70)、CLOSE = (k 620, ζ 1.0)；SwiftUI 的 response = 2π / √k。
enum Layout {
    /// 透明画布（窗口）大小。放宽画布以容纳左向单翼延展、药丸屏悬浮距顶及 140% 缩放下的舒展展开面板。
    static let canvas = CGSize(width: 780, height: 440)

    static let openMinWidth: CGFloat = 440

    /// 按页面内容宽度需求返回展开最小宽度，让日程月历、待办全宽编辑与时光岛等页面更从容。
    static func openMinWidth(for page: IslandPage) -> CGFloat {
        switch page {
        case .agenda: return 484
        case .todo: return 476
        case .timeline: return 496
        case .shelf: return 468
        default: return openMinWidth
        }
    }

    static let avoidanceHandle = CGSize(width: 72, height: 16)
    /// 展开后刘海两侧至少各留 130pt 放日期、电量。
    static let openSideRoom: CGFloat = 260
    /// 展开后刘海下方的高度（顶部安全间距 + 页面内容 + 页面切换条 + 底边距），按页面内容多少分别设定，确保不撞刘海不裁切。
    static func openContentHeight(for page: IslandPage, scale: CGFloat = 1.0) -> CGFloat {
        let base: CGFloat
        switch page {
        case .today: base = 174
        case .music, .messages, .devices, .health: base = 188
        case .quota: base = 206
        case .performance: base = 224
        case .codes, .mail: base = 192
        case .agenda: base = 252
        case .weather: base = 210
        case .focus: base = 186
        case .todo: base = 236
        case .shelf: base = 214
        case .timeline: base = 226
        }
        return (base * scale).rounded()
    }

    /// 页面切换条的高度和它下面的边距。切换条固定占这么高，页面内容放不下时自己滚动或裁掉，不会把切换条挤出岛外。
    static let pageBarHeight: CGFloat = 26
    static let pageBarBottom: CGFloat = 6

    /// 菜单栏内歌词占的宽度（固定宽度，换句时岛体不来回伸缩）。
    static let lyricInBarWidth: CGFloat = 210
    /// 悬停未展开时每侧鼓起多少。
    static let hoverSwell: CGFloat = 5

    /// 单侧翅膀最多多宽：不超出透明画布，留出肩部和阴影。
    static func maxWing(notchWidth: CGFloat) -> CGFloat {
        max(0, canvas.width / 2 - notchWidth / 2 - 22)
    }

    static let peekHeight: CGFloat = 36
    static let lyricRowHeight: CGFloat = 26
    static let lyricRowMinWidth: CGFloat = 300
    static let peekMinWidth: CGFloat = 320
    static let peekDuration: TimeInterval = 3.0

    /// 岛仔 LEAVE_DELAY = 0.12，Mac 触控板移动更随意，略放宽。
    static let leaveDelay: TimeInterval = 0.15

    @MainActor static var openSpring: Animation { Motion.reduced ? .easeOut(duration: 0.18) : .spring(response: 0.35, dampingFraction: 0.72) }
    @MainActor static var closeSpring: Animation { Motion.reduced ? .easeOut(duration: 0.14) : .spring(response: 0.25, dampingFraction: 1.0) }

    /// 按皮肤返回开合弹簧参数：液态玻璃、虹彩光浪与极光夜幕拥有更细腻的弹性过渡。
    @MainActor static func openSpring(for skin: IslandSkin) -> Animation {
        guard !Motion.reduced else { return .easeOut(duration: 0.18) }
        switch skin {
        case .liquidGlass: return .spring(response: 0.36, dampingFraction: 0.60)
        case .prismWave: return .spring(response: 0.33, dampingFraction: 0.58)
        case .aurora: return .spring(response: 0.37, dampingFraction: 0.70)
        default: return openSpring
        }
    }

    @MainActor static func closeSpring(for skin: IslandSkin) -> Animation {
        guard !Motion.reduced else { return .easeOut(duration: 0.14) }
        switch skin {
        case .liquidGlass: return .spring(response: 0.28, dampingFraction: 0.80)
        case .prismWave: return .spring(response: 0.26, dampingFraction: 0.82)
        case .aurora: return .spring(response: 0.27, dampingFraction: 0.86)
        default: return closeSpring
        }
    }
}

/// 细节动效。系统打开「减少动态效果」时一律换成短暂的淡入淡出。
enum Motion {
    @MainActor static var reduced: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }

    /// 展开后内容依次浮现。
    @MainActor static var reveal: Animation { reduced ? .easeOut(duration: 0.12) : .spring(response: 0.42, dampingFraction: 0.82) }
    /// 第 n 个元素晚多少浮现。
    @MainActor static func stagger(_ index: Int) -> Animation {
        reduced ? .easeOut(duration: 0.12) : .spring(response: 0.42, dampingFraction: 0.82).delay(0.035 * Double(index))
    }
    /// 切页、切换选中项。
    @MainActor static var page: Animation { reduced ? .easeInOut(duration: 0.15) : .spring(response: 0.32, dampingFraction: 0.84) }
    /// 悬停鼓起。
    @MainActor static var hover: Animation { reduced ? .easeOut(duration: 0.1) : .spring(response: 0.28, dampingFraction: 0.62) }
    /// 提示弹出。
    @MainActor static var peek: Animation { reduced ? .easeOut(duration: 0.15) : .spring(response: 0.38, dampingFraction: 0.7) }
}

/// 某一时刻岛体的形态。由 IslandModel 根据屏幕、开合、播放状态及非对称翅膀计算。
struct IslandMetrics: Equatable {
    /// 岛体（不含肩部）尺寸。
    var bodySize: CGSize
    var leftWing: CGFloat
    var rightWing: CGFloat
    /// 相对于画布水平中心的偏移量，确保物理刘海居中对齐的同时允许单侧延展。
    var centerOffsetX: CGFloat
    var flare: CGFloat
    var flareHeight: CGFloat
    var radius: CGFloat
    /// 顶部刘海带高度（= 刘海高度）。
    var band: CGFloat
    var notchWidth: CGFloat
    var showsPeek: Bool
    var showsLyricBelow: Bool
    var showsLyricInBar: Bool
    /// 胶囊样式时顶部左右两角的圆角（刘海样式为 0）。
    var topLeft: CGFloat = 0
    var topRight: CGFloat = 0
    /// 岛体顶部距离屏幕最上沿的悬空距离（传统刘海与无挖孔为 0，药丸屏约 7.5pt）。
    var topInset: CGFloat = 0
    /// 两侧排得下的常驻组件。
    var residentLeft: [ResidentItem] = []
    var residentRight: [ResidentItem] = []

    /// 含两侧肩部的外框宽度。
    var shapeWidth: CGFloat { bodySize.width + flare * 2 }
}
