import AppKit
import SwiftUI

/// 系统磨砂材质，强制深色外观，和刘海、暗色界面一致。
struct VisualEffectMaterialView: NSViewRepresentable {
    let material: NSVisualEffectView.Material
    let blendingMode: NSVisualEffectView.BlendingMode

    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.state = .active
        view.appearance = NSAppearance(named: .darkAqua)
        view.material = material
        view.blendingMode = blendingMode
        return view
    }

    func updateNSView(_ nsView: NSVisualEffectView, context: Context) {
        nsView.material = material
        nsView.blendingMode = blendingMode
    }
}

/// 岛体底面：深色 / 毛玻璃两款皮肤，加上刘海融合层、封面氛围光、描边高光和阴影。
struct IslandSurface: View {
    let skin: IslandSkin
    let metrics: IslandMetrics
    let hasNotch: Bool
    let isOpen: Bool
    let hovering: Bool
    let ambientColor: Color?

    private var shape: IslandShape {
        IslandShape(flare: metrics.flare, flareHeight: metrics.flareHeight, radius: metrics.radius)
    }

    var body: some View {
        ZStack(alignment: .top) {
            base

            // 封面氛围光：放歌时从左上角透出一点封面主色，切歌时缓慢过渡。
            if let ambientColor {
                RadialGradient(
                    colors: [ambientColor.opacity(isOpen ? 0.26 : 0.32), ambientColor.opacity(0.06), Color.clear],
                    center: isOpen ? UnitPoint(x: 0.12, y: 0.25) : .leading,
                    startRadius: 4,
                    endRadius: isOpen ? 300 : 110
                )
                .clipShape(shape)
                .allowsHitTesting(false)
                .transition(.opacity)
            }

            // 毛玻璃：刘海一带保持纯黑，和物理刘海无缝衔接；越往下越透。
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

            // 描边高光：只在展开、或毛玻璃时出现，收起的深色岛不描边（不然刘海边上会有一圈亮线）。
            if let stroke = strokeGradient {
                shape
                    .stroke(stroke, lineWidth: 1.2)
                    .clipShape(shape)
                    .allowsHitTesting(false)
            }
        }
        .frame(width: metrics.shapeWidth, height: metrics.bodySize.height)
        .shadow(color: shadowColor, radius: isOpen ? 20 : (hovering ? 6 : 0), x: 0, y: isOpen ? 10 : 2)
        .animation(.easeInOut(duration: 0.6), value: ambientColor)
    }

    @ViewBuilder
    private var base: some View {
        switch skin {
        case .classicBlack:
            shape.fill(Color.black)
        case .darkGlass:
            ZStack {
                VisualEffectMaterialView(material: .hudWindow, blendingMode: .behindWindow)
                Color.black.opacity(0.32)
            }
            .clipShape(shape)
        }
    }

    private var shadowColor: Color {
        if let ambientColor, isOpen { return ambientColor.opacity(0.25) }
        return .black.opacity(isOpen ? 0.45 : 0.3)
    }

    private var strokeGradient: LinearGradient? {
        let glow = ambientColor?.opacity(0.5)
        switch skin {
        case .classicBlack:
            guard isOpen else { return nil }
            return LinearGradient(colors: [Color.clear, glow ?? Color.white.opacity(0.07), Color.white.opacity(0.05)], startPoint: .top, endPoint: .bottom)
        case .darkGlass:
            guard isOpen || metrics.bodySize.height > metrics.band + 1 else { return nil }
            return LinearGradient(colors: [Color.clear, glow ?? Color.white.opacity(0.16), Color.white.opacity(0.08)], startPoint: .top, endPoint: .bottom)
        }
    }
}
