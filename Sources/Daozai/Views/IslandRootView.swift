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
        ZStack(alignment: .top) {
            IslandSurface(
                skin: prefs.skin,
                metrics: metrics,
                hasNotch: model.geometry.hasNotch,
                isOpen: model.isOpen,
                hovering: model.hovering,
                ambientColor: prefs.albumAmbientGlow ? player.ambientColor : nil
            )

            content(metrics)
                .frame(width: metrics.bodySize.width, height: metrics.bodySize.height, alignment: .top)
                .clipShape(IslandShape(flare: 0, flareHeight: 0.5, radius: metrics.radius))
                .contentShape(Rectangle())
                .contextMenu { IslandContextMenu(model: model) }
        }
        // 单侧翅膀时岛体整体平移，刘海仍然在画布正中。
        .offset(x: metrics.centerOffsetX)
        .frame(width: Layout.canvas.width, height: Layout.canvas.height, alignment: .top)
        .opacity(model.fullscreenHidden && model.peek == nil ? 0 : 1)
        .animation(model.isOpen ? Layout.openSpring : (model.hovering ? Motion.hover : Layout.closeSpring), value: metrics)
        .animation(.easeInOut(duration: 0.2), value: model.fullscreenHidden)
        .environment(\.colorScheme, .dark)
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
                metrics: metrics
            )
            .transition(AnyTransition.opacity.animation(.easeInOut(duration: 0.15)))
        }
    }
}
