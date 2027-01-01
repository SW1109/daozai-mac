import SwiftUI
import UniformTypeIdentifiers

/// 整座岛：底面（皮肤）+ 收起 / 展开两套内容。窗口是固定大小的透明画布，岛体贴顶，刘海对齐画布中心。
struct IslandRootView: View {
    @ObservedObject var model: IslandModel
    @ObservedObject var player: NowPlayingService
    @ObservedObject var prefs: Preferences
    @ObservedObject var lyrics: LyricsService
    @ObservedObject var unread: UnreadMonitor

    var body: some View {
        let metrics = model.metrics
        ZStack(alignment: model.dockMirrored ? .bottom : .top) {
            if model.showsAvoidanceHandle {
                Button { model.setOpen(true, requested: true) } label: {
                    Capsule()
                        .fill(prefs.skin.isLight ? Color.white.opacity(0.94) : Color.black.opacity(0.92))
                        .overlay(Capsule().strokeBorder(Color.gray.opacity(0.5), lineWidth: 0.7))
                        .frame(width: 48, height: 5)
                        .frame(width: Layout.avoidanceHandle.width, height: Layout.avoidanceHandle.height)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("展开已避让的小岛")
                .help("窗口与小岛重叠 · 点按展开")
                .contextMenu { IslandContextMenu(model: model, prefs: prefs) }
                .padding(.top, model.geometry.hasHardwareCutout ? (model.geometry.topInset + model.geometry.notchSize.height + (model.geometry.hasPill ? 2 : 0)) : 0)
                .transition(.opacity)
            } else if !(model.fullscreenHidden && model.peek == nil) {
                island(metrics)
                    .opacity(model.hidesRestingPillSurface ? 0 : 1)
                    .padding(.top, model.dockMirrored ? 0 : metrics.topInset)
                    .offset(x: metrics.centerOffsetX)
                    .transition(.opacity)
            }
        }
        .frame(width: Layout.canvas.width, height: Layout.canvas.height, alignment: model.dockMirrored ? .bottom : .top)
        .animation(model.isOpen ? Layout.openSpring(for: prefs.skin) : (model.hovering ? Motion.hover : Layout.closeSpring(for: prefs.skin)), value: metrics)
        .animation(.easeInOut(duration: 0.16), value: model.hidesRestingPillSurface)
        .animation(.easeInOut(duration: 0.2), value: model.fullscreenHidden)
        .animation(.easeInOut(duration: 0.15), value: model.showsAvoidanceHandle)
        .environment(\.colorScheme, IslandPalette.for(prefs.skin).scheme)
    }

    private func island(_ metrics: IslandMetrics) -> some View {
        ZStack(alignment: .top) {
            IslandSurface(
                skin: prefs.skin,
                metrics: metrics,
                hasNotch: model.geometry.hasNotch,
                hasPill: model.geometry.hasPill,
                isOpen: model.isOpen,
                hovering: model.hovering,
                // 悬浮云和虹彩光浪自己处理封面主色；其他皮肤受「透出封面主色」开关控制。
                ambientColor: (prefs.albumAmbientGlow || prefs.skin.usesOwnAmbient) ? player.ambientColor : nil,
                fluidPointer: model.fluidPointer,
                mirrorVertically: model.dockMirrored
            )

            content(metrics)
                .frame(width: metrics.bodySize.width, height: metrics.bodySize.height, alignment: model.dockMirrored ? .bottom : .top)
                // 换皮肤时整体重建一次，所有视图都换上新皮肤的文字颜色。
                .id(prefs.skin)
                .shadow(color: foregroundShadowColor, radius: foregroundShadowRadius, x: 0, y: foregroundShadowRadius > 0 ? 1 : 0)
                .clipShape(IslandShape(flare: 0, flareHeight: 0.5, radius: metrics.radius, topLeft: metrics.topLeft, topRight: metrics.topRight,
                                       mirrorVertically: model.dockMirrored))
                .contentShape(Rectangle())
                .contextMenu { IslandContextMenu(model: model, prefs: prefs) }
        }
    }

    /// 液态玻璃通透无暗纱，为其前景文字加柔和投影，保证在浅色桌面或亮色网页顶栏上仍清晰锐利。
    private var foregroundShadowColor: Color {
        switch prefs.skin {
        case .liquidGlass:
            return .black.opacity(0.42)
        default:
            return .clear
        }
    }

    private var foregroundShadowRadius: CGFloat {
        switch prefs.skin {
        case .liquidGlass: return 2.4
        default: return 0
        }
    }

    @ViewBuilder
    private func content(_ metrics: IslandMetrics) -> some View {
        if model.isOpen {
            ExpandedView(model: model, player: player, battery: model.battery, clock: model.clock, lyrics: lyrics, metrics: metrics)
                .transition(.asymmetric(
                    insertion: AnyTransition.opacity.animation(.easeOut(duration: 0.16).delay(0.04)),
                    removal: AnyTransition.opacity.animation(.easeIn(duration: 0.08))
                ))
        } else {
            CollapsedView(
                model: model,
                player: player,
                clock: model.clock,
                lyrics: lyrics,
                unread: unread,
                performance: model.performance,
                quota: model.quota,
                focus: model.focus,
                health: model.health,
                weather: model.weather,
                bluetooth: model.bluetooth,
                battery: model.battery,
                metrics: metrics
            )
            .transition(AnyTransition.opacity.animation(.easeInOut(duration: 0.15)))
        }
    }
}
