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
                .padding(.top, model.geometry.hasNotch ? model.geometry.notchSize.height : 0)
                .transition(.opacity)
            } else {
                island(metrics)
                    .offset(x: metrics.centerOffsetX)
                    .transition(.opacity)
            }
        }
        .frame(width: Layout.canvas.width, height: Layout.canvas.height, alignment: model.dockMirrored ? .bottom : .top)
        .opacity(model.fullscreenHidden && model.peek == nil ? 0 : 1)
        .animation(model.isOpen ? Layout.openSpring : (model.hovering ? Motion.hover : Layout.closeSpring), value: metrics)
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
                isOpen: model.isOpen,
                hovering: model.hovering,
                // 悬浮云本身就是随封面换色的，不受「透出封面主色」开关影响。
                ambientColor: (prefs.albumAmbientGlow || prefs.skin == .fluid) ? player.ambientColor : nil,
                fluidPointer: model.fluidPointer,
                mirrorVertically: model.dockMirrored
            )

            content(metrics)
                .frame(width: metrics.bodySize.width, height: metrics.bodySize.height, alignment: model.dockMirrored ? .bottom : .top)
                // 换皮肤时整体重建一次，所有视图都换上新皮肤的文字颜色。
                .id(prefs.skin)
                .clipShape(IslandShape(flare: 0, flareHeight: 0.5, radius: metrics.radius, topLeft: metrics.topLeft, topRight: metrics.topRight,
                                       mirrorVertically: model.dockMirrored))
                .contentShape(Rectangle())
                .contextMenu { IslandContextMenu(model: model, prefs: prefs) }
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
