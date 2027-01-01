import SwiftUI

/// 展开状态：顶栏（刘海左侧日期、右侧电量与时间）+ 当前页面 + 页面切换条。
struct ExpandedView: View {
    @ObservedObject var model: IslandModel
    @ObservedObject var player: NowPlayingService
    @ObservedObject var battery: BatteryService
    let clock: ClockService
    let lyrics: LyricsService
    let metrics: IslandMetrics

    /// 有物理刘海或药丸时额外留出顶部安全间隙，彻底杜绝月历日期、专注大字等首行内容被硬件挖孔遮挡。
    private var topSafeGap: CGFloat { model.geometry.hasHardwareCutout ? 8 : 4 }

    /// 页面内容可用的高度：岛体高度减去刘海带、顶部安全间隙和底部切换条。
    private var contentHeight: CGFloat {
        max(0, metrics.bodySize.height - metrics.band - topSafeGap - Layout.pageBarHeight - Layout.pageBarBottom)
    }

    private var pageTransition: AnyTransition {
        if Motion.reduced { return .opacity }
        let dx: CGFloat = 28 * CGFloat(model.pageDirection)
        return .asymmetric(
            insertion: AnyTransition.opacity.combined(with: .offset(x: dx)),
            removal: AnyTransition.opacity.combined(with: .offset(x: -dx * 0.6))
        )
    }

    var body: some View {
        VStack(spacing: 0) {
            HeaderBar(
                clock: clock,
                battery: battery,
                notchWidth: metrics.notchWidth + (model.geometry.hasPill ? 20 : (model.geometry.hasNotch ? 12 : 0)),
                pinned: model.isPinnedOpen,
                onTogglePin: { model.togglePinnedOpen() },
                onSettings: { IslandMenu.openSettings(for: model.page) },
                onScreenDrag: { model.moveIsland?($0) }
            )
            .frame(height: metrics.band)
            .opacity(model.revealed ? 1 : 0)
            .offset(y: model.revealed ? 0 : -4)
            .animation(Motion.stagger(0), value: model.revealed)

            ZStack(alignment: .top) {
                ZStack {
                Group {
                switch model.page {
                case .music:
                    MusicPage(player: player, lyrics: lyrics, volume: model.volume, prefs: model.prefs)
                case .messages:
                    MessagesPage(unread: model.unread, prefs: model.prefs)
                case .agenda:
                    AgendaPage(calendar: model.calendar, editor: model.eventEditor, clock: clock)
                case .codes:
                    CodesPage(codes: model.codes, mail: model.mail, clock: clock, prefs: model.prefs)
                case .weather:
                    WeatherPage(weather: model.weather, clock: clock)
                case .devices:
                    DevicesPage(bluetooth: model.bluetooth, clock: clock, prefs: model.prefs)
                case .performance:
                    PerformancePage(performance: model.performance)
                case .quota:
                    QuotaPage(quota: model.quota, clock: clock)
                case .todo:
                    TodoPage(store: model.todos, editor: model.todoEditor, clock: clock)
                case .focus:
                    FocusPage(focus: model.focus)
                case .health:
                    HealthPage(health: model.health, clock: clock, focusing: model.focus.isFocusing)
                case .mail:
                    MailPage(mail: model.mail, codes: model.codes, clock: clock)
                case .shelf:
                    ShelfPage(shelf: model.shelf, clipboard: model.clipboard, model: model)
                case .timeline:
                    TimelinePage(
                        state: model.timeline,
                        weather: model.weather,
                        calendar: model.calendar,
                        todos: model.todos,
                        clock: clock,
                        onSelectPage: { target in
                            withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) {
                                model.openPage(target)
                            }
                        }
                    )
                case .today:
                    TodayPage(
                        clock: clock,
                        battery: battery,
                        calendar: model.calendar,
                        weather: model.weather,
                        bluetooth: model.bluetooth,
                        todos: model.todos,
                        focus: model.focus,
                        onSelectPage: { target in
                            withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) {
                                model.openPage(target)
                            }
                        }
                    )
                }
                }
                // 切页：新页面从切换方向滑入，旧页面淡出。
                .id(model.page)
                .transition(pageTransition)
                }

                if let banner = model.expandedHealthBanner {
                    ExpandedHealthBanner(
                        kind: banner,
                        serving: model.health.serving,
                        sitMinutes: model.health.sitMinutes,
                        onAction: {
                            switch banner {
                            case .water: model.health.drink()
                            case .sit: model.health.stoodUp()
                            }
                            model.dismissHealthBanner()
                        },
                        onDismiss: { model.dismissHealthBanner() }
                    )
                    .padding(.top, 4)
                    .transition(.move(edge: .top).combined(with: .opacity))
                    .zIndex(10)
                }
            }
            .animation(.spring(response: 0.32, dampingFraction: 0.82), value: model.expandedHealthBanner)
            // 固定高度并裁剪：内容再多也不会把切换条挤出岛外；顶部留出安全间隙避开黑刘海。
            .frame(maxWidth: .infinity)
            .frame(height: contentHeight)
            .padding(.top, topSafeGap)
            .clipped()
            .opacity(model.revealed ? 1 : 0)
            .scaleEffect(model.revealed ? 1 : 0.97, anchor: .top)
            .offset(y: model.revealed ? 0 : 8)
            .animation(Motion.stagger(1), value: model.revealed)

            PageBar(pages: model.prefs.enabledPages, selection: $model.page)
                .frame(height: Layout.pageBarHeight)
                .opacity(model.revealed ? 1 : 0)
                .offset(y: model.revealed ? 0 : 6)
                .animation(Motion.stagger(2), value: model.revealed)
        }
        .padding(.horizontal, 20)
        .padding(.bottom, Layout.pageBarBottom)
        .foregroundStyle(Color.ink)
        .onAppear { model.revealContent() }
    }
}

struct HeaderBar: View {
    @ObservedObject var clock: ClockService
    @ObservedObject var battery: BatteryService
    let notchWidth: CGFloat
    let pinned: Bool
    let onTogglePin: () -> Void
    let onSettings: () -> Void
    let onScreenDrag: (Bool) -> Void

    var body: some View {
        HStack(spacing: 0) {
            HStack(spacing: 6) {
                Text(Formatters.monthDayWeek.string(from: clock.now))
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Color.ink.opacity(0.85))
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                    .contentShape(Rectangle())
                    .gesture(DragGesture(minimumDistance: 6, coordinateSpace: .global)
                        .onChanged { _ in onScreenDrag(false) }
                        .onEnded { _ in onScreenDrag(true) })
                    .help("连接多个显示器时，拖动日期可移动小岛")
                Button(action: onTogglePin) {
                    Image(systemName: pinned ? "pin.fill" : "pin")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(pinned ? Color.orange : Color.ink.opacity(0.45))
                        .frame(width: 18, height: 18)
                        .background(Circle().fill(Color.ink.opacity(pinned ? 0.16 : 0)))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(pinned ? "取消保持展开" : "保持展开（移开鼠标不收起）")
                Button(action: onSettings) {
                    Image(systemName: "gearshape.fill")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(Color.ink.opacity(0.45))
                        .frame(width: 18, height: 18)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("设置（也可以在小岛上点右键）")
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            Color.clear.frame(width: notchWidth)

            HStack(spacing: 6) {
                if battery.hasBattery, let level = battery.level {
                    BatteryGlyph(level: level, charging: battery.isCharging || battery.isPluggedIn)
                    Text("\(level)%")
                        .font(.system(size: 11, weight: .medium))
                        .monospacedDigit()
                }
                Text(ClockOptions.current.text(clock.now))
                    .font(.system(size: 12, weight: .semibold))
                    .monospacedDigit()
                    .minimumScaleFactor(0.8)
                    .contentTransition(.numericText())
                    .animation(.easeOut(duration: 0.3), value: clock.now)
            }
            .lineLimit(1)
            .frame(maxWidth: .infinity, alignment: .trailing)
        }
    }
}

struct PageBar: View {
    let pages: [IslandPage]
    @Binding var selection: IslandPage

    var body: some View {
        HStack(spacing: 2) {
            ForEach(pages) { page in
                let selected = page == selection
                Button {
                    withAnimation(Motion.page) { selection = page }
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: page.symbol)
                            .font(.system(size: 11, weight: .semibold))
                        if selected {
                            Text(page.title)
                                .font(.system(size: 11, weight: .semibold))
                                .fixedSize()
                                .transition(.opacity.combined(with: .scale(scale: 0.8, anchor: .leading)))
                        }
                    }
                    // 页面多时收紧一点，13 个页面也能排进一行。
                    .padding(.horizontal, pages.count > 12 ? 5 : (pages.count > 10 ? 6 : 8))
                    .frame(minWidth: pages.count > 12 ? 22 : (pages.count > 10 ? 24 : 26))
                    .frame(height: 22)
                    .background(Capsule().fill(Color.ink.opacity(selected ? 0.16 : 0)))
                    .foregroundStyle(Color.ink.opacity(selected ? 0.95 : 0.5))
                    // 点击区域比看到的胶囊大一圈，图标之间的空隙也算，不容易点空。
                    .padding(.vertical, 2)
                    .contentShape(Rectangle())
                }
                .buttonStyle(PressScaleStyle())
                .help(page.title)
            }
        }
        .frame(maxWidth: .infinity)
        .animation(Motion.page, value: selection)
    }
}

/// 按下时轻微缩小、松开回弹。
struct PressScaleStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.9 : 1)
            .animation(.spring(response: 0.22, dampingFraction: 0.6), value: configuration.isPressed)
    }
}

/// 展开面板内弹出的紧凑健康提醒横幅（避免浏览其他页面时错过喝水或久坐提醒）。
struct ExpandedHealthBanner: View {
    let kind: HealthService.Kind
    let serving: Int
    let sitMinutes: Int
    let onAction: () -> Void
    let onDismiss: () -> Void

    private var isWater: Bool { kind == .water }

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: isWater ? "drop.fill" : "figure.walk")
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(isWater ? Color.cyan : Color.green)
            Text(isWater ? "喝水时间到了（\(serving) ml）" : "已经坐了 \(sitMinutes) 分钟，起来活动一下")
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(Color.ink)
                .lineLimit(1)
            Spacer(minLength: 4)
            Button(isWater ? "记一杯" : "站起来了") {
                onAction()
            }
            .buttonStyle(PressScaleStyle())
            .font(.system(size: 10.5, weight: .semibold))
            .foregroundStyle(isWater ? Color.cyan : Color.green)
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(Capsule().fill((isWater ? Color.cyan : Color.green).opacity(0.18)))
            .contentShape(Rectangle())

            Button {
                onDismiss()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 9.5, weight: .bold))
                    .foregroundStyle(Color.ink.opacity(0.55))
                    .frame(width: 18, height: 18)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("关闭提醒")
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color.black.opacity(0.72))
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(Color.white.opacity(0.16), lineWidth: 0.5)
                )
        )
        .shadow(color: .black.opacity(0.28), radius: 8, y: 3)
    }
}
