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
    let cornerRadius: CGFloat
    let tint: NSColor?
    var fallbackMaterial: NSVisualEffectView.Material = .hudWindow
    var fallbackDark: Bool = true

    func makeNSView(context: Context) -> NSView {
        if #available(macOS 26.0, *) {
            let view = NSGlassEffectView()
            view.style = .clear
            view.cornerRadius = cornerRadius
            view.tintColor = tint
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
            glass.cornerRadius = cornerRadius
            glass.tintColor = tint
            return
        }
        if let fallback = nsView as? NSVisualEffectView {
            fallback.material = fallbackMaterial
            fallback.blendingMode = .behindWindow
            fallback.appearance = NSAppearance(named: fallbackDark ? .darkAqua : .aqua)
        }
    }
}

/// 岛体底面：八款皮肤，加上封面氛围光、动态光学材质、描边高光和阴影。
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

    /// 透明标在收起且无弹出提示时进入纯透明模式。
    private var transparentCollapsed: Bool {
        skin == .transparent && !isOpen && !metrics.showsPeek
    }

    private var shape: IslandShape {
        IslandShape(flare: metrics.flare, flareHeight: metrics.flareHeight, radius: metrics.radius, topLeft: metrics.topLeft, topRight: metrics.topRight,
                    mirrorVertically: mirrorVertically)
    }

    var body: some View {
        ZStack(alignment: .top) {
            base

            // 封面氛围光：放歌时从左上角透出一点封面主色，切歌时缓慢过渡。悬浮云、虹彩光浪和透明标收起态自行处理。
            if let ambientColor, !skin.usesOwnAmbient, !transparentCollapsed {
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

            // 毛玻璃·深与透明标展开态：顶部与刘海自然衔接，往下渐透。
            if skin == .darkGlass || (skin == .transparent && !transparentCollapsed) {
                LinearGradient(
                    stops: [
                        .init(color: .black, location: 0),
                        .init(color: .black.opacity(0.94), location: min(1, metrics.band / max(metrics.bodySize.height, 1))),
                        .init(color: .black.opacity(isOpen ? 0.30 : 0.55), location: 1),
                    ],
                    startPoint: mirrorVertically ? .bottom : .top,
                    endPoint: mirrorVertically ? .top : .bottom
                )
                .clipShape(shape)
                .allowsHitTesting(false)
            }

            if skin == .fluid {
                fluidLayers
            }

            if skin == .liquidGlass {
                LiquidGlassOverlay(
                    shape: shape,
                    isOpen: isOpen,
                    hovering: hovering,
                    ambientColor: ambientColor,
                    pointer: fluidPointer
                )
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

            // 描边：深色皮肤只在展开时描一道淡淡的高光（收起时贴着刘海不描，不然刘海边上会有一圈亮线）；
            // 浅色皮肤始终描一道细边，放在浅色桌面上也看得清轮廓；液态玻璃和虹彩光浪在各自光学层中独立绘制晶边。
            if let stroke = strokeGradient {
                shape
                    .stroke(stroke, lineWidth: skin.isLight ? 1 : 1.2)
                    .clipShape(shape)
                    .allowsHitTesting(false)
            }
        }
        .frame(width: metrics.shapeWidth, height: metrics.bodySize.height)
        .shadow(color: shadowColor, radius: shadowRadius, x: 0, y: shadowOffsetY)
        .animation(.easeInOut(duration: 0.6), value: ambientColor)
    }

    /// 浅色底上封面光要淡一些，不然像脏了一块。
    private var ambientStrength: Double {
        if skin == .liquidGlass { return 0.62 }
        return skin.isLight ? 0.55 : 1
    }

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
        case .liquidGlass:
            ZStack {
                NativeLiquidGlassView(
                    cornerRadius: metrics.radius,
                    tint: NSColor(srgbRed: 0.06, green: 0.09, blue: 0.14, alpha: isOpen ? 0.24 : 0.34)
                )
                // 轻微暗调通透纱层：防止纯白桌面下白色文字发虚，同时保留折射通透感。
                Color(red: 0.05, green: 0.08, blue: 0.13).opacity(isOpen ? 0.24 : 0.30)
            }
            .clipShape(shape)
        case .prismWave:
            if isOpen || metrics.showsPeek {
                ZStack {
                    NativeLiquidGlassView(
                        cornerRadius: metrics.radius,
                        tint: NSColor(srgbRed: 0.02, green: 0.03, blue: 0.06, alpha: 0.36)
                    )
                    // 黑曜石至透明折射玻璃分段渐变（参考 mixicecream.prism-wave 4/5 处分界）。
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
                // 收起态静谧深黑，零背景采样开销、与刘海自然衔接。
                shape.fill(Color(red: 0.085, green: 0.092, blue: 0.112))
            }
        case .transparent:
            if transparentCollapsed {
                // 收起时完全透明（悬停预展开时轻微浮现轮廓），仅保留前景时间与图标。
                shape.fill(Color.black.opacity(hovering ? 0.16 : 0.001))
            } else {
                ZStack {
                    VisualEffectMaterialView(material: .hudWindow, blendingMode: .behindWindow)
                    Color.black.opacity(0.36)
                }
                .clipShape(shape)
            }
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
        if transparentCollapsed { return .clear }
        if skin == .liquidGlass {
            return .black.opacity(isOpen ? 0.34 : (hovering ? 0.22 : 0.16))
        }
        if skin == .prismWave {
            if isOpen { return Color(red: 0.18, green: 0.48, blue: 0.72).opacity(0.28) }
            return .black.opacity(hovering ? 0.30 : 0.18)
        }
        if let ambientColor, isOpen { return ambientColor.opacity(skin.isLight ? 0.18 : 0.25) }
        if skin.isLight { return .black.opacity(isOpen ? 0.22 : 0.12) }
        return .black.opacity(isOpen ? 0.45 : 0.3)
    }

    private var shadowRadius: CGFloat {
        if transparentCollapsed { return 0 }
        if skin == .liquidGlass { return isOpen ? 22 : (hovering ? 10 : 6) }
        return isOpen ? 20 : (hovering ? 6 : (skin.isLight ? 3 : 0))
    }

    private var shadowOffsetY: CGFloat {
        if transparentCollapsed { return 0 }
        return isOpen ? 10 : 2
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
        case .transparent:
            if transparentCollapsed {
                guard hovering else { return nil }
                return LinearGradient(colors: [Color.white.opacity(0.22), Color.white.opacity(0.08)], startPoint: .top, endPoint: .bottom)
            }
            return LinearGradient(colors: [Color.white.opacity(0.10), glow ?? Color.white.opacity(0.18), Color.white.opacity(0.08)], startPoint: .top, endPoint: .bottom)
        case .cream:
            return LinearGradient(colors: [Color(red: 0.55, green: 0.38, blue: 0.22).opacity(0.18), Color(red: 0.55, green: 0.38, blue: 0.22).opacity(0.24)], startPoint: .top, endPoint: .bottom)
        case .glassLight:
            return LinearGradient(colors: [Color.white.opacity(0.75), Color.black.opacity(0.10)], startPoint: .top, endPoint: .bottom)
        case .liquidGlass, .prismWave:
            return nil
        }
    }
}

// MARK: - 液态玻璃光学层（参考 cayww.liquid-glass）

/// 水滴动态光学层：顶部湿润反光、青绿折射导光、冷暖微色散、随鼠标游走的水滴焦点与双侧迎光晶边。
struct LiquidGlassOverlay: View {
    let shape: IslandShape
    let isOpen: Bool
    let hovering: Bool
    let ambientColor: Color?
    @ObservedObject var pointer: FluidPointer

    var body: some View {
        GeometryReader { proxy in
            let size = proxy.size
            let center = CGPoint(x: size.width / 2, y: size.height / 2)
            let p = pointer.point
            // 根据指针相对中心的位置动态偏转迎光方向（默认左上入射）。
            let lightPoint: UnitPoint = {
                guard let p, !Motion.reduced, size.width > 1, size.height > 1 else {
                    return UnitPoint(x: 0.24, y: 0.08)
                }
                let nx = min(max(p.x / size.width, 0.06), 0.94)
                let ny = min(max(p.y / size.height, 0.04), 0.55)
                return UnitPoint(x: nx, y: ny)
            }()
            let oppositePoint = UnitPoint(x: 1 - lightPoint.x, y: min(1, 1 - lightPoint.y * 0.6))

            ZStack {
                // 顶部湿润液面反光（球面水滴天光）。
                LinearGradient(
                    stops: [
                        .init(color: Color.white.opacity(isOpen ? 0.19 : 0.16), location: 0),
                        .init(color: Color(red: 0.72, green: 0.92, blue: 1.0).opacity(0.06), location: 0.32),
                        .init(color: Color.clear, location: 0.68),
                        .init(color: Color(red: 0.52, green: 0.90, blue: 0.84).opacity(isOpen ? 0.09 : 0.06), location: 1),
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )

                // 水滴内侧导光（迎光青冰色 + 背光薄荷折射）。
                shape
                    .stroke(
                        LinearGradient(
                            colors: [
                                Color(red: 0.74, green: 0.95, blue: 1.0).opacity(isOpen ? 0.36 : 0.26),
                                Color.clear,
                                Color(red: 0.52, green: 0.90, blue: 0.82).opacity(isOpen ? 0.24 : 0.16),
                            ],
                            startPoint: lightPoint,
                            endPoint: oppositePoint
                        ),
                        lineWidth: isOpen ? 7 : 4.5
                    )
                    .blur(radius: isOpen ? 5 : 3)

                // 倒角暗带：增强玻璃透镜边缘立体厚度。
                shape
                    .stroke(Color.black.opacity(isOpen ? 0.16 : 0.12), lineWidth: 2.2)
                    .blur(radius: 1.2)

                // 随指针流动的水滴聚焦光斑与柔润色散。
                if let p, !Motion.reduced {
                    let focus = UnitPoint(x: p.x / max(size.width, 1), y: p.y / max(size.height, 1))
                    RadialGradient(
                        colors: [
                            Color.white.opacity(hovering ? 0.22 : 0.16),
                            Color(red: 0.60, green: 0.90, blue: 0.98).opacity(0.08),
                            Color.clear,
                        ],
                        center: focus,
                        startRadius: 2,
                        endRadius: isOpen ? 145 : 85
                    )
                    .animation(.easeOut(duration: 0.2), value: p)
                } else {
                    // 静态微光重心。
                    RadialGradient(
                        colors: [Color.white.opacity(0.11), Color.clear],
                        center: UnitPoint(x: center.x / max(size.width, 1), y: 0.18),
                        startRadius: 2,
                        endRadius: isOpen ? 180 : 90
                    )
                }

                // 边缘红青微色散丝线（模拟玻璃边缘色散 chroma）。
                shape
                    .stroke(Color(red: 0.44, green: 0.88, blue: 1.0).opacity(isOpen ? 0.32 : 0.22), lineWidth: 1.0)
                    .offset(x: -0.5, y: -0.4)
                shape
                    .stroke((ambientColor ?? Color(red: 1.0, green: 0.72, blue: 0.86)).opacity(isOpen ? 0.24 : 0.16), lineWidth: 0.9)
                    .offset(x: 0.5, y: 0.4)

                // 极细晶白高光描边（迎光最强，背光渐柔）。
                shape
                    .stroke(
                        LinearGradient(
                            stops: [
                                .init(color: Color.white.opacity(isOpen ? 0.84 : 0.62), location: 0),
                                .init(color: Color.white.opacity(0.22), location: 0.48),
                                .init(color: Color(red: 0.78, green: 0.94, blue: 1.0).opacity(isOpen ? 0.52 : 0.34), location: 1),
                            ],
                            startPoint: lightPoint,
                            endPoint: oppositePoint
                        ),
                        lineWidth: isOpen ? 1.25 : 1.0
                    )
            }
            .clipShape(shape)
        }
        .allowsHitTesting(false)
    }
}

// MARK: - 虹彩光浪（参考 mixicecream.prism-wave 与鸿蒙实况窗流光）

/// 收起态静谧深黑配微弱冷暖晶边（零帧率消耗）；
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
                // 收起态：微弱冷暖流光边界提示（悬停时轻亮），无后台帧动画。
                shape
                    .stroke(
                        LinearGradient(
                            colors: [
                                Color(red: 0.96, green: 0.68, blue: 0.34).opacity(hovering ? 0.55 : 0.24),
                                Color.white.opacity(hovering ? 0.32 : 0.12),
                                Color(red: 0.28, green: 0.72, blue: 0.98).opacity(hovering ? 0.58 : 0.26),
                            ],
                            startPoint: .leading,
                            endPoint: .trailing
                        ),
                        lineWidth: 1.0
                    )
            }

            if isOpen {
                // 极细冷暖色散晶边（左琥珀暖光、中冰白、右冰青冷光）。
                shape
                    .stroke(
                        LinearGradient(
                            stops: [
                                .init(color: Color(red: 0.96, green: 0.68, blue: 0.34).opacity(0.68), location: 0),
                                .init(color: Color(red: 0.88, green: 0.62, blue: 0.94).opacity(0.55), location: 0.32),
                                .init(color: Color(red: 0.94, green: 0.97, blue: 1.0).opacity(0.82), location: 0.52),
                                .init(color: Color(red: 0.34, green: 0.76, blue: 0.98).opacity(0.76), location: 1),
                            ],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        ),
                        lineWidth: 1.15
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

            // 动态滚动的五色光带（带循环首尾平滑）。
            let phase = (t * 0.14 + pointerShift * 0.2).truncatingRemainder(dividingBy: 1.0)
            let normalized = phase < 0 ? phase + 1 : phase
            let shiftIndex = Int(normalized * Double(Self.palette.count)) % Self.palette.count
            let ordered = (0...Self.palette.count).map { Self.palette[(shiftIndex + $0) % Self.palette.count] }
            let waveGradient = GraphicsContext.Shading.linearGradient(
                Gradient(colors: ordered),
                startPoint: CGPoint(x: 0, y: baseY),
                endPoint: CGPoint(x: w, y: baseY)
            )

            // 1. 底部扩散虹彩柔光晕（照亮透明玻璃过渡区）。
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

            // 2. 副光浪（交错反相演进，增加鸿蒙流体层次）。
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

            // 3. 主光浪白芯亮脊（中间最亮、两端渐隐）。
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

            // 4. 播放音乐时将封面主色轻轻融入流光边缘。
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

            // 5. 鸿蒙点光源指针光晕。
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
