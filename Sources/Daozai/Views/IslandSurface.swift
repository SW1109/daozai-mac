import AppKit
import SwiftUI

/// 系统磨砂材质。`dark` 决定用深色还是浅色外观。
struct VisualEffectMaterialView: NSViewRepresentable {
    let material: NSVisualEffectView.Material
    let blendingMode: NSVisualEffectView.BlendingMode
    var dark: Bool = true

    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.state = .active
        view.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        view.material = material
        view.blendingMode = blendingMode
        return view
    }

    func updateNSView(_ nsView: NSVisualEffectView, context: Context) {
        nsView.material = material
        nsView.blendingMode = blendingMode
        nsView.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
    }
}

/// 岛体底面：五款皮肤，加上封面氛围光、描边高光和阴影。
struct IslandSurface: View {
    let skin: IslandSkin
    let metrics: IslandMetrics
    let hasNotch: Bool
    let isOpen: Bool
    let hovering: Bool
    let ambientColor: Color?
    let fluidPointer: FluidPointer
    var mirrorVertically: Bool = false

    /// 悬浮云没有封面时的中性色（岛仔 fluid.rs NEUTRAL）。
    static let neutral = Color(red: 0.62, green: 0.66, blue: 0.74)
    static let cream = Color(red: 1, green: 243 / 255, blue: 228 / 255)

    private var shape: IslandShape {
        IslandShape(flare: metrics.flare, flareHeight: metrics.flareHeight, radius: metrics.radius, topLeft: metrics.topLeft, topRight: metrics.topRight,
                    mirrorVertically: mirrorVertically)
    }

    var body: some View {
        ZStack(alignment: .top) {
            base

            // 封面氛围光：放歌时从左上角透出一点封面主色，切歌时缓慢过渡。悬浮云自己处理封面颜色。
            if let ambientColor, skin != .fluid {
                RadialGradient(
                    colors: [ambientColor.opacity(ambientStrength * (isOpen ? 0.26 : 0.32)), ambientColor.opacity(ambientStrength * 0.06), Color.clear],
                    center: isOpen ? UnitPoint(x: 0.12, y: 0.25) : .leading,
                    startRadius: 4,
                    endRadius: isOpen ? 300 : 110
                )
                .clipShape(shape)
                .allowsHitTesting(false)
                .transition(.opacity)
            }

            // 毛玻璃·深：刘海一带保持纯黑，和物理刘海无缝衔接；越往下越透。
            if skin == .darkGlass {
                LinearGradient(
                    stops: [
                        .init(color: .black, location: 0),
                        .init(color: .black.opacity(0.94), location: min(1, metrics.band / max(metrics.bodySize.height, 1))),
                        .init(color: .black.opacity(isOpen ? 0.30 : 0.55), location: 1),
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )
                .clipShape(shape)
                .allowsHitTesting(false)
            }

            if skin == .fluid {
                fluidLayers
            }

            // 描边：深色皮肤只在展开时描一道淡淡的高光（收起时贴着刘海不描，不然刘海边上会有一圈亮线）；
            // 浅色皮肤始终描一道细边，放在浅色桌面上也看得清轮廓。
            if let stroke = strokeGradient {
                shape
                    .stroke(stroke, lineWidth: skin.isLight ? 1 : 1.2)
                    .clipShape(shape)
                    .allowsHitTesting(false)
            }
        }
        .frame(width: metrics.shapeWidth, height: metrics.bodySize.height)
        .shadow(color: shadowColor, radius: isOpen ? 20 : (hovering ? 6 : (skin.isLight ? 3 : 0)), x: 0, y: isOpen ? 10 : 2)
        .animation(.easeInOut(duration: 0.6), value: ambientColor)
    }

    /// 浅色底上封面光要淡一些，不然像脏了一块。
    private var ambientStrength: Double { skin.isLight ? 0.55 : 1 }

    @ViewBuilder
    private var base: some View {
        switch skin {
        case .classicBlack:
            shape.fill(Color.black)
        case .cream:
            shape.fill(Self.cream)
        case .glassLight:
            ZStack {
                VisualEffectMaterialView(material: .popover, blendingMode: .behindWindow, dark: false)
                Color.white.opacity(isOpen ? 0.52 : 0.62)
            }
            .clipShape(shape)
        case .darkGlass:
            ZStack {
                VisualEffectMaterialView(material: .hudWindow, blendingMode: .behindWindow)
                Color.black.opacity(0.32)
            }
            .clipShape(shape)
        case .fluid:
            VisualEffectMaterialView(material: .hudWindow, blendingMode: .behindWindow)
                .clipShape(shape)
        }
    }

    // MARK: - 悬浮云（移植自岛仔 fluid.rs）

    /// 中性微灰底：收起时整体半透（像磨砂玻璃），展开时顶部实、下半渐透，压得住文字。
    @ViewBuilder
    private var fluidLayers: some View {
        let topGray = isOpen ? 36.0 / 255 : 54.0 / 255
        let bottomGray = isOpen ? 22.0 / 255 : 50.0 / 255
        let topAlpha = isOpen ? 0.88 : 0.52
        let bottomAlpha = isOpen ? 0.34 : 0.52
        let tint = ambientColor ?? Self.neutral
        ZStack(alignment: .topLeading) {
            LinearGradient(
                colors: [Color(white: topGray).opacity(topAlpha), Color(white: bottomGray).opacity(bottomAlpha)],
                startPoint: .top,
                endPoint: .bottom
            )
            // 封面主色淡彩：贴着封面那一侧（左边）最浓，往右很快变淡。换歌时只换色、不提亮。
            LinearGradient(
                stops: [
                    .init(color: tint.opacity(isOpen ? 0.22 : 0.16), location: 0),
                    .init(color: tint.opacity(0.07), location: 0.32),
                    .init(color: tint.opacity(0.045), location: 1),
                ],
                startPoint: .leading,
                endPoint: .trailing
            )
            .animation(.easeOut(duration: 0.45), value: ambientColor)
            FluidGlow(pointer: fluidPointer)
        }
        .clipShape(shape)
        .allowsHitTesting(false)
    }

    private var shadowColor: Color {
        if let ambientColor, isOpen { return ambientColor.opacity(skin.isLight ? 0.18 : 0.25) }
        if skin.isLight { return .black.opacity(isOpen ? 0.22 : 0.12) }
        return .black.opacity(isOpen ? 0.45 : 0.3)
    }

    private var strokeGradient: LinearGradient? {
        let glow = ambientColor?.opacity(0.5)
        switch skin {
        case .classicBlack:
            guard isOpen else { return nil }
            return LinearGradient(colors: [Color.clear, glow ?? Color.white.opacity(0.07), Color.white.opacity(0.05)], startPoint: .top, endPoint: .bottom)
        case .darkGlass, .fluid:
            guard isOpen || metrics.bodySize.height > metrics.band + 1 || skin == .fluid else { return nil }
            return LinearGradient(colors: [Color.white.opacity(skin == .fluid ? 0.10 : 0), glow ?? Color.white.opacity(0.16), Color.white.opacity(0.08)], startPoint: .top, endPoint: .bottom)
        case .cream:
            return LinearGradient(colors: [Color(red: 0.55, green: 0.38, blue: 0.22).opacity(0.18), Color(red: 0.55, green: 0.38, blue: 0.22).opacity(0.24)], startPoint: .top, endPoint: .bottom)
        case .glassLight:
            return LinearGradient(colors: [Color.white.opacity(0.75), Color.black.opacity(0.10)], startPoint: .top, endPoint: .bottom)
        }
    }
}

/// 悬浮云的光标光晕：跟着鼠标的一团很淡、很散的光，移开就慢慢消失。
struct FluidGlow: View {
    @ObservedObject var pointer: FluidPointer

    var body: some View {
        GeometryReader { proxy in
            let point = pointer.point ?? CGPoint(x: proxy.size.width / 2, y: proxy.size.height / 2)
            RadialGradient(
                colors: [Color.white.opacity(0.13), Color.white.opacity(0.04), Color.clear],
                center: UnitPoint(x: point.x / max(proxy.size.width, 1), y: point.y / max(proxy.size.height, 1)),
                startRadius: 0,
                endRadius: 150
            )
            .opacity(pointer.point == nil || Motion.reduced ? 0 : 1)
            .animation(.easeOut(duration: 0.22), value: pointer.point)
        }
    }
}
