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

/// 苹果 macOS 26+ 原生液态玻璃底层封装；旧系统自动回退到高通透磨砂材质。
struct NativeLiquidGlassView: NSViewRepresentable {
    enum GlassStyle {
        case clear
        case regular
    }

    let cornerRadius: CGFloat
    let tint: NSColor?
    var style: GlassStyle = .clear
    var interactive: Bool = false
    var fallbackMaterial: NSVisualEffectView.Material = .hudWindow
    var fallbackDark: Bool = true

    func makeNSView(context: Context) -> NSView {
        if #available(macOS 26.0, *) {
            let view = NSGlassEffectView()
            view.style = style == .regular ? .regular : .clear
            view.cornerRadius = cornerRadius
            view.tintColor = tint
            if #available(macOS 27.0, *) {
                view.effectIsInteractive = interactive
            }
            return view
        }
        let fallback = NSVisualEffectView()
        fallback.state = .active
        fallback.appearance = NSAppearance(named: fallbackDark ? .darkAqua : .aqua)
        fallback.material = fallbackMaterial
        fallback.blendingMode = .behindWindow
        return fallback
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        if #available(macOS 26.0, *), let glass = nsView as? NSGlassEffectView {
            glass.style = style == .regular ? .regular : .clear
            glass.cornerRadius = cornerRadius
            glass.tintColor = tint
            if #available(macOS 27.0, *) {
                glass.effectIsInteractive = interactive
            }
            return
        }
        if let fallback = nsView as? NSVisualEffectView {
            fallback.material = fallbackMaterial
            fallback.blendingMode = .behindWindow
            fallback.appearance = NSAppearance(named: fallbackDark ? .darkAqua : .aqua)
        }
    }
}

/// 岛体底面：六款精选皮肤，加上封面氛围光、原生水滴透视光学材质、动态极光/流光和柔和投影。
struct IslandSurface: View {
    let skin: IslandSkin
    let metrics: IslandMetrics
    let hasNotch: Bool
    var hasPill: Bool = false
    let isOpen: Bool
    let hovering: Bool
    let ambientColor: Color?
    let fluidPointer: FluidPointer
    var mirrorVertically: Bool = false

    static let neutral = Color(red: 0.62, green: 0.66, blue: 0.74)

    private var shape: IslandShape {
        IslandShape(flare: metrics.flare, flareHeight: metrics.flareHeight, radius: metrics.radius, topLeft: metrics.topLeft, topRight: metrics.topRight,
                    mirrorVertically: mirrorVertically)
    }

    var body: some View {
        ZStack(alignment: .top) {
            base

            // 封面氛围光：放歌时从左上角透出一点封面主色（深空柔雾、虹彩光浪、极光夜幕自行融合）。
            if let ambientColor, !skin.usesOwnAmbient {
                RadialGradient(
                    colors: [ambientColor.opacity(ambientStrength * (isOpen ? 0.24 : 0.30)), ambientColor.opacity(ambientStrength * 0.06), Color.clear],
                    center: isOpen ? UnitPoint(x: 0.12, y: 0.25) : .leading,
                    startRadius: 4,
                    endRadius: isOpen ? 300 : 110
                )
                .clipShape(shape)
                .allowsHitTesting(false)
                .transition(.opacity)
            }

            // 深空柔雾：顶部衔接物理刘海、下方柔雾渐透并融合封面淡彩与指针柔光晕。
            if skin == .darkGlass {
                darkGlassLayers
            }

            if skin == .liquidGlass {
                if #available(macOS 26.0, *) {
                    // macOS 26+ 使用 SwiftUI 原生 .glassEffect 水滴光学折射通道，不额外叠加雾层遮罩。
                    EmptyView()
                } else {
                    LiquidGlassOverlay(
                        shape: shape,
                        isOpen: isOpen,
                        hovering: hovering,
                        pointer: fluidPointer
                    )
                }
            }

            if skin == .prismWave {
                PrismWaveOverlay(
                    shape: shape,
                    isOpen: isOpen || metrics.showsPeek,
                    hovering: hovering,
                    ambientColor: ambientColor,
                    pointer: fluidPointer,
                    mirrorVertically: mirrorVertically
                )
            }

            if skin == .aurora {
                AuroraOverlay(
                    shape: shape,
                    isOpen: isOpen || metrics.showsPeek,
                    hovering: hovering,
                    ambientColor: ambientColor,
                    pointer: fluidPointer,
                    mirrorVertically: mirrorVertically
                )
            }

            // 仅在需要边界支撑的皮肤上绘制极淡柔边；液态玻璃完全依靠原生水滴光学层折射透视，绝不叠加硬边框。
            if let stroke = strokeGradient {
                shape
                    .stroke(stroke, lineWidth: skin.isLight ? 0.8 : 1.0)
                    .clipShape(shape)
                    .allowsHitTesting(false)
            }
        }
        .frame(width: metrics.shapeWidth, height: metrics.bodySize.height)
        .shadow(color: shadowColor, radius: shadowRadius, x: 0, y: shadowOffsetY)
        .animation(.easeInOut(duration: 0.6), value: ambientColor)
    }

    private var ambientStrength: Double {
        if skin == .liquidGlass { return 0.42 }
        return skin.isLight ? 0.55 : 1.0
    }

    @ViewBuilder
    private var base: some View {
        switch skin {
        case .liquidGlass:
            if #available(macOS 26.0, *) {
                // 直接在清晰层上应用系统原生 .glassEffect(.clear.interactive(), in: shape)，避免离屏裁切破坏水滴折射。
                Color.clear
                    .glassEffect(
                        (ambientColor.map { Glass.clear.tint($0.opacity(0.12)) } ?? Glass.clear).interactive(),
                        in: shape
                    )
            } else {
                VisualEffectMaterialView(material: .hudWindow, blendingMode: .behindWindow)
                    .clipShape(shape)
            }
        case .prismWave:
            if isOpen || metrics.showsPeek {
                ZStack {
                    NativeLiquidGlassView(
                        cornerRadius: metrics.radius,
                        tint: NSColor(srgbRed: 0.02, green: 0.03, blue: 0.06, alpha: 0.36),
                        style: .clear
                    )
                    LinearGradient(
                        stops: [
                            .init(color: Color(red: 0.016, green: 0.018, blue: 0.028).opacity(0.95), location: 0),
                            .init(color: Color(red: 0.018, green: 0.022, blue: 0.036).opacity(0.88), location: 0.62),
                            .init(color: Color(red: 0.03, green: 0.045, blue: 0.075).opacity(0.42), location: 0.86),
                            .init(color: Color(red: 0.04, green: 0.06, blue: 0.10).opacity(0.26), location: 1),
                        ],
                        startPoint: mirrorVertically ? .bottom : .top,
                        endPoint: mirrorVertically ? .top : .bottom
                    )
                }
                .clipShape(shape)
            } else {
                shape.fill(Color(red: 0.085, green: 0.092, blue: 0.112))
            }
        case .aurora:
            ZStack {
                VisualEffectMaterialView(material: .hudWindow, blendingMode: .behindWindow)
                LinearGradient(
                    stops: [
                        .init(color: Color(red: 0.022, green: 0.036, blue: 0.082).opacity(0.94), location: 0),
                        .init(color: Color(red: 0.026, green: 0.046, blue: 0.102).opacity(isOpen ? 0.78 : 0.86), location: 0.55),
                        .init(color: Color(red: 0.036, green: 0.065, blue: 0.135).opacity(isOpen ? 0.56 : 0.72), location: 1),
                    ],
                    startPoint: mirrorVertically ? .bottom : .top,
                    endPoint: mirrorVertically ? .top : .bottom
                )
            }
            .clipShape(shape)
        case .darkGlass:
            ZStack {
                VisualEffectMaterialView(material: .hudWindow, blendingMode: .behindWindow)
                Color.black.opacity(0.26)
            }
            .clipShape(shape)
        case .glassLight:
            ZStack {
                VisualEffectMaterialView(material: .popover, blendingMode: .behindWindow, dark: false)
                Color.white.opacity(isOpen ? 0.50 : 0.60)
            }
            .clipShape(shape)
        case .classicBlack:
            shape.fill(Color.black)
        }
    }

    /// 深空柔雾：顶部衔接刘海渐透 + 左侧封面淡彩 + 轻柔光标光晕（融合原「悬浮云」精华）。
    @ViewBuilder
    private var darkGlassLayers: some View {
        let tint = ambientColor ?? Self.neutral
        ZStack(alignment: .topLeading) {
            LinearGradient(
                stops: [
                    .init(color: .black, location: 0),
                    .init(color: .black.opacity(0.92), location: min(1, metrics.band / max(metrics.bodySize.height, 1))),
                    .init(color: .black.opacity(isOpen ? 0.32 : 0.54), location: 1),
                ],
                startPoint: mirrorVertically ? .bottom : .top,
                endPoint: mirrorVertically ? .top : .bottom
            )
            LinearGradient(
                stops: [
                    .init(color: tint.opacity(isOpen ? 0.20 : 0.14), location: 0),
                    .init(color: tint.opacity(0.06), location: 0.34),
                    .init(color: tint.opacity(0.02), location: 1),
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
        // 阴影半径为 0 时必须彻底透明，否则 SwiftUI 会按 shadowOffsetY 在药丸下方画出一条 2pt 锐利暗边。
        if shadowRadius <= 0 { return .clear }
        if skin == .liquidGlass {
            if #available(macOS 26.0, *) {
                // 原生 .glassEffect 自带立体投影，不加 SwiftUI 离屏 .shadow 以保留完整水滴折射。
                return .clear
            }
            return .black.opacity(isOpen ? 0.22 : (hovering ? 0.14 : 0.10))
        }
        if skin == .prismWave {
            if isOpen { return Color(red: 0.18, green: 0.48, blue: 0.72).opacity(0.26) }
            return .black.opacity(hovering ? 0.28 : 0.16)
        }
        if skin == .aurora {
            if isOpen { return Color(red: 0.12, green: 0.46, blue: 0.56).opacity(0.24) }
            return .black.opacity(hovering ? 0.26 : 0.16)
        }
        if let ambientColor, isOpen { return ambientColor.opacity(skin.isLight ? 0.16 : 0.24) }
        if skin.isLight { return .black.opacity(isOpen ? 0.20 : 0.11) }
        return .black.opacity(isOpen ? 0.42 : 0.28)
    }

    private var shadowRadius: CGFloat {
        if hasPill && !isOpen && !hovering && !metrics.showsPeek && !metrics.showsLyricBelow {
            return 0
        }
        if skin == .liquidGlass {
            if #available(macOS 26.0, *) { return 0 }
            return isOpen ? 18 : (hovering ? 9 : 7)
        }
        return isOpen ? 20 : (hovering ? 6 : (skin.isLight ? 3 : 0))
    }

    private var shadowOffsetY: CGFloat {
        guard shadowRadius > 0 else { return 0 }
        return isOpen ? 9 : 2
    }

    private var strokeGradient: LinearGradient? {
        let glow = ambientColor?.opacity(0.45)
        switch skin {
        case .classicBlack:
            guard isOpen else { return nil }
            let topEdge = hasPill ? (glow ?? Color.white.opacity(0.08)) : Color.clear
            return LinearGradient(colors: [topEdge, glow ?? Color.white.opacity(0.07), Color.white.opacity(0.05)], startPoint: .top, endPoint: .bottom)
        case .darkGlass:
            guard isOpen || metrics.bodySize.height > metrics.band + 1 else { return nil }
            let topEdge = hasPill ? (glow ?? Color.white.opacity(0.14)) : Color.clear
            return LinearGradient(colors: [topEdge, glow ?? Color.white.opacity(0.14), Color.white.opacity(0.07)], startPoint: .top, endPoint: .bottom)
        case .glassLight:
            return LinearGradient(colors: [Color.white.opacity(0.45), Color.black.opacity(0.06)], startPoint: .top, endPoint: .bottom)
        case .liquidGlass, .prismWave, .aurora:
            return nil
        }
    }
}

// MARK: - 液态玻璃水滴透视光学层（无硬边框）

/// 仅提供无边界球面天光漫反射与随指针游走的水滴内部折射亮斑，完全保留系统原生液态玻璃的清澈透视感。
struct LiquidGlassOverlay: View {
    let shape: IslandShape
    let isOpen: Bool
    let hovering: Bool
    @ObservedObject var pointer: FluidPointer

    var body: some View {
        GeometryReader { proxy in
            let size = proxy.size
            let p = pointer.point
            ZStack {
                // 顶部极轻薄球面天光漫反射，无实线边界。
                LinearGradient(
                    stops: [
                        .init(color: Color.white.opacity(isOpen ? 0.09 : 0.06), location: 0),
                        .init(color: Color.clear, location: 0.26),
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )

                // 随指针柔缓游走的水滴内部折射亮斑。
                if let p, !Motion.reduced, size.width > 1, size.height > 1 {
                    let focus = UnitPoint(x: min(max(p.x / size.width, 0), 1), y: min(max(p.y / size.height, 0), 1))
                    RadialGradient(
                        colors: [
                            Color.white.opacity(hovering ? 0.14 : 0.09),
                            Color(red: 0.72, green: 0.92, blue: 1.0).opacity(0.04),
                            Color.clear,
                        ],
                        center: focus,
                        startRadius: 4,
                        endRadius: isOpen ? 165 : 95
                    )
                    .animation(.easeOut(duration: 0.24), value: p)
                }
            }
            .clipShape(shape)
        }
        .allowsHitTesting(false)
    }
}

// MARK: - 极光夜幕（深邃墨蓝玻璃 + 双层低饱和极光丝带）

/// 收起态静谧深蓝并仅透出极淡微光；展开态绘制柔缓呼吸的北极光双层丝带与极微弱星光柔边。
struct AuroraOverlay: View {
    let shape: IslandShape
    let isOpen: Bool
    let hovering: Bool
    let ambientColor: Color?
    @ObservedObject var pointer: FluidPointer
    let mirrorVertically: Bool

    var body: some View {
        ZStack {
            if isOpen {
                if Motion.reduced {
                    AuroraCanvas(
                        time: 1.0,
                        pointer: pointer.point,
                        ambientColor: ambientColor,
                        mirrorVertically: mirrorVertically
                    )
                } else {
                    TimelineView(.animation(minimumInterval: 1.0 / 24.0)) { context in
                        AuroraCanvas(
                            time: context.date.timeIntervalSinceReferenceDate,
                            pointer: pointer.point,
                            ambientColor: ambientColor,
                            mirrorVertically: mirrorVertically
                        )
                    }
                }
            } else {
                shape
                    .stroke(
                        LinearGradient(
                            colors: [
                                Color(red: 0.18, green: 0.82, blue: 0.68).opacity(hovering ? 0.26 : 0.10),
                                Color(red: 0.24, green: 0.66, blue: 0.94).opacity(hovering ? 0.22 : 0.08),
                                Color(red: 0.48, green: 0.42, blue: 0.88).opacity(hovering ? 0.24 : 0.09),
                            ],
                            startPoint: .leading,
                            endPoint: .trailing
                        ),
                        lineWidth: 0.8
                    )
            }

            if isOpen {
                shape
                    .stroke(
                        LinearGradient(
                            colors: [
                                Color(red: 0.20, green: 0.82, blue: 0.72).opacity(0.16),
                                Color.white.opacity(0.12),
                                Color(red: 0.44, green: 0.56, blue: 0.94).opacity(0.16),
                            ],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        ),
                        lineWidth: 0.85
                    )
            }
        }
        .clipShape(shape)
        .allowsHitTesting(false)
    }
}

private struct AuroraCanvas: View {
    let time: TimeInterval
    let pointer: CGPoint?
    let ambientColor: Color?
    let mirrorVertically: Bool

    var body: some View {
        Canvas { context, size in
            guard size.width > 12, size.height > 12 else { return }
            let t = time * 0.55
            let w = size.width
            let h = size.height
            let baseY = mirrorVertically ? h * 0.26 : h * 0.74
            let shift: Double = {
                guard let pointer else { return 0 }
                return Double((pointer.x / max(w, 1)) - 0.5) * 0.9
            }()

            let auroraGradient = GraphicsContext.Shading.linearGradient(
                Gradient(colors: [
                    Color(red: 0.18, green: 0.82, blue: 0.68),
                    Color(red: 0.24, green: 0.66, blue: 0.94),
                    Color(red: 0.48, green: 0.42, blue: 0.88),
                    Color(red: 0.18, green: 0.82, blue: 0.68),
                ]),
                startPoint: CGPoint(x: 0, y: baseY),
                endPoint: CGPoint(x: w, y: baseY)
            )

            let steps = 36
            var primary = Path()
            var secondary = Path()
            for i in 0...steps {
                let u = Double(i) / Double(steps)
                let x = CGFloat(u) * w
                let env = sin(u * .pi)
                let y1 = baseY + CGFloat(sin(u * .pi * 1.9 + t + shift) * 14.0 + cos(u * .pi * 3.1 - t * 0.7) * 6.0) * CGFloat(0.4 + 0.6 * env)
                let y2 = baseY + (mirrorVertically ? 10 : -10) + CGFloat(cos(u * .pi * 2.2 - t * 0.85 - shift * 0.6) * 10.0) * CGFloat(0.35 + 0.65 * env)
                if i == 0 {
                    primary.move(to: CGPoint(x: x, y: y1))
                    secondary.move(to: CGPoint(x: x, y: y2))
                } else {
                    primary.addLine(to: CGPoint(x: x, y: y1))
                    secondary.addLine(to: CGPoint(x: x, y: y2))
                }
            }

            context.drawLayer { layer in
                layer.addFilter(.blur(radius: 24))
                layer.opacity = 0.34
                layer.stroke(primary, with: auroraGradient, style: StrokeStyle(lineWidth: 34, lineCap: .round, lineJoin: .round))
            }
            context.drawLayer { layer in
                layer.addFilter(.blur(radius: 16))
                layer.opacity = 0.26
                layer.stroke(secondary, with: auroraGradient, style: StrokeStyle(lineWidth: 18, lineCap: .round, lineJoin: .round))
            }

            if let ambientColor {
                context.drawLayer { layer in
                    layer.opacity = 0.12
                    layer.fill(
                        Path(CGRect(x: 0, y: 0, width: w, height: h)),
                        with: .radialGradient(
                            Gradient(colors: [ambientColor, .clear]),
                            center: CGPoint(x: w * 0.18, y: baseY),
                            startRadius: 8,
                            endRadius: w * 0.45
                        )
                    )
                }
            }

            if let pointer {
                let halo = CGRect(x: pointer.x - 105, y: pointer.y - 105, width: 210, height: 210)
                context.drawLayer { layer in
                    layer.opacity = 0.18
                    layer.fill(
                        Path(ellipseIn: halo),
                        with: .radialGradient(
                            Gradient(colors: [Color(red: 0.42, green: 0.88, blue: 0.84), .clear]),
                            center: pointer,
                            startRadius: 2,
                            endRadius: 105
                        )
                    )
                }
            }
        }
    }
}

// MARK: - 虹彩光浪（参考 mixicecream.prism-wave 与鸿蒙实况窗流光）

/// 收起态静谧深黑配微弱冷暖流光边（零帧率消耗）；
/// 展开态在黑曜石玻璃中绘出双层白芯五色流光波浪与指针点光源。
struct PrismWaveOverlay: View {
    let shape: IslandShape
    let isOpen: Bool
    let hovering: Bool
    let ambientColor: Color?
    @ObservedObject var pointer: FluidPointer
    let mirrorVertically: Bool

    var body: some View {
        ZStack {
            if isOpen {
                if Motion.reduced {
                    PrismWaveCanvas(
                        time: 1.2,
                        pointer: pointer.point,
                        ambientColor: ambientColor,
                        mirrorVertically: mirrorVertically
                    )
                } else {
                    TimelineView(.animation(minimumInterval: 1.0 / 30.0)) { context in
                        PrismWaveCanvas(
                            time: context.date.timeIntervalSinceReferenceDate,
                            pointer: pointer.point,
                            ambientColor: ambientColor,
                            mirrorVertically: mirrorVertically
                        )
                    }
                }
            } else {
                shape
                    .stroke(
                        LinearGradient(
                            colors: [
                                Color(red: 0.96, green: 0.68, blue: 0.34).opacity(hovering ? 0.50 : 0.22),
                                Color.white.opacity(hovering ? 0.28 : 0.10),
                                Color(red: 0.28, green: 0.72, blue: 0.98).opacity(hovering ? 0.52 : 0.24),
                            ],
                            startPoint: .leading,
                            endPoint: .trailing
                        ),
                        lineWidth: 0.9
                    )
            }

            if isOpen {
                // 收敛后的极细冷暖色散晶边，避免过于生硬。
                shape
                    .stroke(
                        LinearGradient(
                            stops: [
                                .init(color: Color(red: 0.96, green: 0.68, blue: 0.34).opacity(0.42), location: 0),
                                .init(color: Color(red: 0.88, green: 0.62, blue: 0.94).opacity(0.36), location: 0.32),
                                .init(color: Color(red: 0.94, green: 0.97, blue: 1.0).opacity(0.48), location: 0.52),
                                .init(color: Color(red: 0.34, green: 0.76, blue: 0.98).opacity(0.46), location: 1),
                            ],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        ),
                        lineWidth: 0.9
                    )
            }
        }
        .clipShape(shape)
        .allowsHitTesting(false)
    }
}

/// 居中全宽双层白芯五色光浪画布（冰青 → 靛蓝 → 幻紫 → 桃粉 → 暖金琥珀）。
private struct PrismWaveCanvas: View {
    let time: TimeInterval
    let pointer: CGPoint?
    let ambientColor: Color?
    let mirrorVertically: Bool

    private static let palette: [Color] = [
        Color(red: 0.34, green: 0.76, blue: 0.98), // 冰青
        Color(red: 0.46, green: 0.56, blue: 0.96), // 靛蓝
        Color(red: 0.76, green: 0.52, blue: 0.92), // 幻紫
        Color(red: 0.94, green: 0.58, blue: 0.74), // 桃粉
        Color(red: 0.96, green: 0.70, blue: 0.36), // 暖金琥珀
    ]

    var body: some View {
        Canvas { context, size in
            guard size.width > 10, size.height > 10 else { return }
            let t = time * 1.15
            let w = size.width
            let h = size.height
            let baseY = mirrorVertically ? h * 0.24 : h * 0.76
            let pointerShift: Double = {
                guard let pointer else { return 0 }
                return Double((pointer.x / max(w, 1)) - 0.5) * 1.1
            }()

            let phase = (t * 0.14 + pointerShift * 0.2).truncatingRemainder(dividingBy: 1.0)
            let normalized = phase < 0 ? phase + 1 : phase
            let shiftIndex = Int(normalized * Double(Self.palette.count)) % Self.palette.count
            let ordered = (0...Self.palette.count).map { Self.palette[(shiftIndex + $0) % Self.palette.count] }
            let waveGradient = GraphicsContext.Shading.linearGradient(
                Gradient(colors: ordered),
                startPoint: CGPoint(x: 0, y: baseY),
                endPoint: CGPoint(x: w, y: baseY)
            )

            var ribbon = Path()
            let steps = 42
            for i in 0...steps {
                let u = Double(i) / Double(steps)
                let x = CGFloat(u) * w
                let env = sin(u * .pi)
                let y = baseY + CGFloat(
                    sin(u * .pi * 2.4 + t * 1.3 + pointerShift) * 10.0
                    + cos(u * .pi * 3.8 - t * 0.95) * 5.0
                ) * CGFloat(0.45 + 0.55 * env)
                if i == 0 { ribbon.move(to: CGPoint(x: x, y: y)) } else { ribbon.addLine(to: CGPoint(x: x, y: y)) }
            }
            context.drawLayer { layer in
                layer.addFilter(.blur(radius: 16))
                layer.opacity = 0.52
                layer.stroke(ribbon, with: waveGradient, style: StrokeStyle(lineWidth: 26, lineCap: .round, lineJoin: .round))
            }

            var subWave = Path()
            for i in 0...steps {
                let u = Double(i) / Double(steps)
                let x = CGFloat(u) * w
                let env = sin(u * .pi)
                let y = baseY + (mirrorVertically ? 7 : -7) + CGFloat(
                    cos(u * .pi * 2.8 - t * 1.45 - pointerShift * 0.7) * 7.5
                    + sin(u * .pi * 4.5 + t * 1.1) * 3.2
                ) * CGFloat(0.35 + 0.65 * env)
                if i == 0 { subWave.move(to: CGPoint(x: x, y: y)) } else { subWave.addLine(to: CGPoint(x: x, y: y)) }
            }
            context.drawLayer { layer in
                layer.addFilter(.blur(radius: 7))
                layer.opacity = 0.44
                layer.stroke(subWave, with: waveGradient, style: StrokeStyle(lineWidth: 9, lineCap: .round, lineJoin: .round))
            }

            context.drawLayer { layer in
                layer.addFilter(.blur(radius: 2.2))
                layer.opacity = 0.62
                layer.stroke(
                    ribbon,
                    with: .linearGradient(
                        Gradient(colors: [.clear, .white.opacity(0.92), Color(red: 0.78, green: 0.96, blue: 1.0).opacity(0.95), .white.opacity(0.92), .clear]),
                        startPoint: CGPoint(x: 0, y: baseY),
                        endPoint: CGPoint(x: w, y: baseY)
                    ),
                    style: StrokeStyle(lineWidth: 2.6, lineCap: .round, lineJoin: .round)
                )
            }

            if let ambientColor {
                let glowRect = CGRect(x: 0, y: mirrorVertically ? 0 : h * 0.45, width: w, height: h * 0.55)
                context.drawLayer { layer in
                    layer.opacity = 0.14
                    layer.fill(
                        Path(glowRect),
                        with: .radialGradient(
                            Gradient(colors: [ambientColor, .clear]),
                            center: CGPoint(x: w * 0.22, y: baseY),
                            startRadius: 8,
                            endRadius: w * 0.52
                        )
                    )
                }
            }

            if let pointer {
                let haloRect = CGRect(x: pointer.x - 110, y: pointer.y - 110, width: 220, height: 220)
                context.drawLayer { layer in
                    layer.opacity = 0.24
                    layer.fill(
                        Path(ellipseIn: haloRect),
                        with: .radialGradient(
                            Gradient(colors: [
                                Color(red: 0.78, green: 0.94, blue: 1.0),
                                Color(red: 0.76, green: 0.52, blue: 0.92).opacity(0.35),
                                .clear,
                            ]),
                            center: pointer,
                            startRadius: 2,
                            endRadius: 110
                        )
                    )
                }
            }
        }
    }
}

/// 轻柔光标光晕：跟着鼠标的一团淡散光，移开后慢慢消失。
struct FluidGlow: View {
    @ObservedObject var pointer: FluidPointer

    var body: some View {
        GeometryReader { proxy in
            let point = pointer.point ?? CGPoint(x: proxy.size.width / 2, y: proxy.size.height / 2)
            RadialGradient(
                colors: [Color.white.opacity(0.12), Color.white.opacity(0.035), Color.clear],
                center: UnitPoint(x: point.x / max(proxy.size.width, 1), y: point.y / max(proxy.size.height, 1)),
                startRadius: 0,
                endRadius: 150
            )
            .opacity(pointer.point == nil || Motion.reduced ? 0 : 1)
            .animation(.easeOut(duration: 0.22), value: pointer.point)
        }
    }
}
