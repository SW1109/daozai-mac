import AppKit
import SwiftUI

/// 岛上内容的配色。岛上的页面、图标都按「黑底白字」画，换成浅色皮肤时只换这几种颜色：
/// 白字 → 墨色（`Color.ink`），黑底 → 纸色（`Color.paper`）。对应岛仔 skin_paint.rs 的调色板。
///
/// 不用 SwiftUI 的环境值（只装 Command Line Tools 时用不了宏），存成全局的当前配色；
/// 换皮肤时 IslandRootView 用 `.id(skin)` 整体重建一次，所有视图都会读到新颜色。
struct IslandPalette: Equatable {
    /// 原来白色的地方用的颜色。
    var ink: Color
    /// 原来黑色的地方用的颜色。
    var paper: Color
    var inkNS: NSColor
    var paperNS: NSColor
    /// 浅色底（奶油、毛玻璃·浅）。
    var light: Bool
    /// 区分奶油、毛玻璃·浅这两款浅色皮肤（它们 `light` 都是 true 但纸色、墨色不同），
    /// 表情序列图换色时用来分别缓存。
    var cacheToken: String

    /// 0–1 的 RGB 分量，供像素级换色用。
    var paperComponents: (Double, Double, Double) { Self.components(paperNS) }
    var inkComponents: (Double, Double, Double) { Self.components(inkNS) }

    private static func components(_ color: NSColor) -> (Double, Double, Double) {
        let converted = color.usingColorSpace(.deviceRGB) ?? color
        return (Double(converted.redComponent), Double(converted.greenComponent), Double(converted.blueComponent))
    }

    var scheme: ColorScheme { light ? .light : .dark }

    nonisolated(unsafe) static var current = IslandPalette.for(.classicBlack)

    static func `for`(_ skin: IslandSkin) -> IslandPalette {
        switch skin {
        case .cream:
            // 奶油（参考 Oyen）：暖白底、深棕字。
            return IslandPalette(ink: Color(red: 46 / 255, green: 32 / 255, blue: 22 / 255),
                                 paper: Color(red: 1, green: 243 / 255, blue: 228 / 255),
                                 inkNS: NSColor(srgbRed: 46 / 255, green: 32 / 255, blue: 22 / 255, alpha: 1),
                                 paperNS: NSColor(srgbRed: 1, green: 243 / 255, blue: 228 / 255, alpha: 1),
                                 light: true, cacheToken: "cream")
        case .glassLight:
            // 毛玻璃·浅：白色磨砂、近黑字。
            return IslandPalette(ink: Color(red: 22 / 255, green: 22 / 255, blue: 26 / 255),
                                 paper: .white,
                                 inkNS: NSColor(srgbRed: 22 / 255, green: 22 / 255, blue: 26 / 255, alpha: 1),
                                 paperNS: .white,
                                 light: true, cacheToken: "glassLight")
        case .classicBlack, .darkGlass, .fluid, .liquidGlass, .prismWave, .transparent:
            return IslandPalette(ink: .white, paper: .black, inkNS: .white, paperNS: .black, light: false, cacheToken: "dark")
        }
    }

    static func apply(_ skin: IslandSkin) {
        current = .for(skin)
    }
}

extension ShapeStyle where Self == Color {
    /// 岛上的文字、图标颜色（深色皮肤是白色）。
    static var ink: Color { IslandPalette.current.ink }
    /// 岛上原来黑色的地方（深色皮肤是黑色）。
    static var paper: Color { IslandPalette.current.paper }
}

/// 时间的显示方式。移植自岛仔 model.rs 的 clock_text。
struct ClockOptions: Equatable {
    var twelveHour = false
    /// 0 不显示；1 上午 / 下午；2 凌晨、上午、中午、下午、傍晚、晚上。
    var period = 0
    var seconds = false

    nonisolated(unsafe) static var current = ClockOptions()

    func text(hour: Int, minute: Int, second: Int) -> String {
        var digits: String
        if twelveHour {
            let h = hour % 12 == 0 ? 12 : hour % 12
            digits = String(format: "%d:%02d", h, minute)
        } else {
            digits = String(format: "%02d:%02d", hour, minute)
        }
        if seconds { digits += String(format: ":%02d", second) }
        let label: String
        switch period {
        case 1:
            label = hour >= 12 ? "下午" : "上午"
        case 2:
            switch hour {
            case 0...5: label = "凌晨"
            case 6...10: label = "上午"
            case 11...12: label = "中午"
            case 13...16: label = "下午"
            case 17...18: label = "傍晚"
            default: label = "晚上"
            }
        default:
            return digits
        }
        return label + " " + digits
    }

    func text(_ date: Date) -> String {
        let c = Calendar.current.dateComponents([.hour, .minute, .second], from: date)
        return text(hour: c.hour ?? 0, minute: c.minute ?? 0, second: c.second ?? 0)
    }

    /// 「HH:mm[:ss]」→ 显示文字；格式不对时返回 --:--。用于自检，与岛仔的用例一致。
    func text(parsing clock: String) -> String {
        let parts = clock.split(separator: ":").map { Int($0) }
        guard parts.count == 2 || parts.count == 3, parts.allSatisfy({ $0 != nil }),
              let h = parts[0], let m = parts[1], (0..<24).contains(h), (0..<60).contains(m) else {
            return seconds ? "--:--:--" : "--:--"
        }
        let s = parts.count == 3 ? (parts[2] ?? 0) : 0
        guard (0..<60).contains(s) else { return seconds ? "--:--:--" : "--:--" }
        return text(hour: h, minute: m, second: s)
    }
}

/// 悬浮云皮肤的光晕位置（岛体局部坐标，左上角为原点）。单独一个对象，鼠标移动时只重画光晕这一层。
@MainActor
final class FluidPointer: ObservableObject {
    @Published var point: CGPoint?

    func update(_ next: CGPoint?) {
        let rounded = next.map { CGPoint(x: ($0.x / 2).rounded() * 2, y: ($0.y / 2).rounded() * 2) }
        if rounded != point { point = rounded }
    }
}
