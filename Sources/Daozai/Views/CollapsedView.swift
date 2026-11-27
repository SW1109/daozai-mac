import SwiftUI
import AppKit

/// 收起状态：贴合刘海；放歌、有未读或开了常驻显示时伸出翅膀。
/// 翅膀可以只往左长（默认，不挡右边的状态栏图标），歌词也可以放在菜单栏里刘海左边，不挡下方的应用窗口。
struct CollapsedView: View {
    @ObservedObject var model: IslandModel
    @ObservedObject var player: NowPlayingService
    @ObservedObject var clock: ClockService
    @ObservedObject var lyrics: LyricsService
    @ObservedObject var unread: UnreadMonitor
    @ObservedObject var performance: PerformanceService
    @ObservedObject var quota: QuotaService
    @ObservedObject var focus: FocusTimer
    @ObservedObject var health: HealthService
    let metrics: IslandMetrics

    private var isPlaying: Bool { player.current?.isPlaying ?? false }
    private var leftOnly: Bool { model.prefs.wingDirection == .leftOnly }
    private var wingMode: CollapsedWingMode { metrics.showsPeek ? .none : model.collapsedWingMode }
    private var iconSize: CGFloat { max(14, min(metrics.band - 10, 20)) }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                leftWing
                    .frame(width: metrics.leftWing, alignment: .leading)
                    .clipped()
                center.frame(width: metrics.notchWidth)
                rightWing
                    .frame(width: metrics.rightWing, alignment: .trailing)
                    .clipped()
            }
            .frame(height: metrics.band)
            .clipped()

            if let peek = model.peek {
                PeekRow(peek: peek, artwork: player.artwork)
                    .frame(height: Layout.peekHeight)
                    .id(peek.id)
                    .transition(.asymmetric(
                        insertion: AnyTransition.opacity.combined(with: .offset(y: -8)).combined(with: .scale(scale: 0.94, anchor: .top)).animation(Motion.peek),
                        removal: AnyTransition.opacity.animation(.easeIn(duration: 0.12))
                    ))
            } else if metrics.showsLyricBelow, let line = lyrics.collapsedLine {
                CollapsedLyricRow(text: line, alignment: .center)
                    .padding(.horizontal, 16)
                    .frame(height: Layout.lyricRowHeight)
                    .padding(.bottom, 4)
                    .transition(.opacity)
            }
        }
        .frame(width: metrics.bodySize.width, height: metrics.bodySize.height, alignment: .top)
        .contentShape(Rectangle())
        .onTapGesture { model.tapCollapsed() }
    }

    // MARK: - 左翼

    @ViewBuilder
    private var leftWing: some View {
        HStack(spacing: 7) {
            leftContent
                .id(wingMode)
                .transition(.opacity.combined(with: .scale(scale: 0.7)))
            if metrics.showsLyricInBar, let line = lyrics.collapsedLine {
                CollapsedLyricRow(text: line, alignment: .leading)
                    .frame(maxWidth: .infinity)
                    .transition(.opacity.combined(with: .move(edge: .trailing)))
            }
        }
        .padding(.leading, 10)
        .padding(.trailing, metrics.showsLyricInBar ? 8 : 4)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .animation(Motion.page, value: wingMode)
    }

    @ViewBuilder
    private var leftContent: some View {
        switch wingMode {
        case .music:
            HStack(spacing: 6) {
                artwork
                if leftOnly { EqualizerBars(playing: isPlaying, color: equalizerColor) }
            }
        case .musicAndUnread:
            HStack(spacing: 6) {
                artwork
                if leftOnly, let first = unread.items.first { UnreadAppIcon(item: first, size: iconSize, dot: true) }
            }
        case .unread:
            if let first = unread.items.first {
                HStack(spacing: 5) {
                    UnreadAppIcon(item: first, size: iconSize, dot: false)
                    if leftOnly { UnreadCountPill(text: unread.totalText) }
                }
            }
        case .network:
            if let sample = performance.latest {
                if leftOnly {
                    VStack(alignment: .leading, spacing: 0) {
                        rate("arrow.down", .cyan, sample.download)
                        rate("arrow.up", .purple, sample.upload)
                    }
                } else {
                    rate("arrow.down", .cyan, sample.download)
                }
            }
        case .pinnedQuota:
            if let pinned = quota.pinnedDisplay {
                let c = pinned.account.displayTint
                HStack(spacing: 4) {
                    Circle().fill(Color(red: c.0, green: c.1, blue: c.2)).frame(width: 6, height: 6)
                    Text(pinned.account.alias)
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.88))
                        .lineLimit(1)
                    if leftOnly { quotaValue(pinned.snapshot) }
                }
            }
        case .focus:
            HStack(spacing: 5) {
                Image(systemName: focus.phase == .focus ? "timer" : "cup.and.saucer.fill")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(focus.phase == .focus ? FocusPage.focusTop : FocusPage.rest)
                    .symbolEffect(.pulse, isActive: !Motion.reduced)
                if leftOnly { focusClock }
            }
        case .health:
            HStack(spacing: 4) {
                if health.waterPending {
                    Image(systemName: "drop.fill").foregroundStyle(.cyan)
                }
                if health.sitPending {
                    Image(systemName: "figure.walk").foregroundStyle(.green)
                }
            }
            .font(.system(size: 11, weight: .bold))
            .symbolEffect(.pulse, isActive: !Motion.reduced)
        case .date:
            residentDate
        case .pet:
            HStack(spacing: 4) {
                PetView(pet: model.pet, height: max(16, min(metrics.band - 6, 26)))
                if leftOnly && isPlaying {
                    EqualizerBars(playing: true, color: equalizerColor)
                        .scaleEffect(0.8)
                }
            }
        case .none:
            // 只有歌词时，左边放一个小律动条，表示是正在播放的歌词。
            if metrics.showsLyricInBar {
                EqualizerBars(playing: isPlaying, color: equalizerColor)
                    .scaleEffect(0.8)
            }
        }
    }

    // MARK: - 右翼（对称延展时才有内容）

    @ViewBuilder
    private var rightWing: some View {
        Group {
            switch wingMode {
            case .musicAndUnread:
                if let first = unread.items.first { UnreadAppIcon(item: first, size: iconSize, dot: true) }
            case .unread:
                UnreadCountPill(text: unread.totalText)
            case .music:
                EqualizerBars(playing: isPlaying, color: equalizerColor)
            case .network:
                if let sample = performance.latest { rate("arrow.up", .purple, sample.upload) }
            case .pinnedQuota:
                if let pinned = quota.pinnedDisplay { quotaValue(pinned.snapshot) }
            case .focus:
                focusClock
            case .health:
                Text(health.waterPending ? "喝水" : "起身")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(health.waterPending ? Color.cyan : Color.green)
            case .date:
                residentDateRight
            case .pet:
                if isPlaying {
                    EqualizerBars(playing: true, color: equalizerColor)
                        .scaleEffect(0.8)
                }
            case .none:
                EmptyView()
            }
        }
        .opacity(leftOnly ? 0 : 1)
        .id(wingMode)
        .transition(.opacity.combined(with: .scale(scale: 0.7)))
        .padding(.trailing, 10)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .trailing)
    }

    // MARK: - 小部件

    private var artwork: some View {
        ArtworkView(image: player.artwork, size: iconSize, corner: 5)
            .id(player.current?.trackKey ?? "")
            .transition(.opacity.combined(with: .scale(scale: 0.8)))
            .animation(.easeInOut(duration: 0.3), value: player.current?.trackKey ?? "")
    }

    // MARK: - 常驻日期（对应岛仔 resident_date.rs）

    private var lunar: LunarInfo? { LunarCache.shared.info(for: clock.now) }

    private var shortDate: String {
        let c = Calendar.current.dateComponents([.month, .day], from: clock.now)
        return "\(c.month ?? 0)月\(c.day ?? 0)日"
    }

    private var weekday: String {
        let names = ["周日", "周一", "周二", "周三", "周四", "周五", "周六"]
        return names[(Calendar.current.component(.weekday, from: clock.now) - 1) % 7]
    }

    private func lunarLine(size: CGFloat, color: Color) -> some View {
        HStack(spacing: 3) {
            if let lunar {
                Text(lunar.label)
                    .font(.system(size: size, weight: .medium))
                    .foregroundStyle(color)
                if let term = lunar.solarTerm {
                    Text(term)
                        .font(.system(size: max(size - 1.5, 7), weight: .semibold))
                        .padding(.horizontal, 4)
                        .frame(height: size + 3)
                        .background(Capsule().fill(Color(red: 0.11, green: 0.18, blue: 0.25)))
                }
            }
        }
        .lineLimit(1)
        .fixedSize()
    }

    /// 左翼：「仅向左」时把要显示的都放这里；两侧对称时左边放日期。
    @ViewBuilder
    private var residentDate: some View {
        let accessory = model.prefs.collapsedAccessory
        Group {
            if leftOnly {
                switch accessory {
                case .date:
                    HStack(spacing: 4) {
                        Text(shortDate).font(.system(size: 11, weight: .semibold))
                        Text(weekday).font(.system(size: 10, weight: .medium)).foregroundStyle(.white.opacity(0.6))
                    }
                case .lunar:
                    lunarLine(size: 11, color: .white)
                default:
                    VStack(alignment: .leading, spacing: 0) {
                        Text("\(shortDate) \(weekday)").font(.system(size: 9, weight: .semibold))
                        lunarLine(size: 8, color: Color.white.opacity(0.65))
                    }
                }
            } else if accessory == .lunar {
                lunarLine(size: 10.5, color: .white)
            } else {
                Text(shortDate).font(.system(size: 10.5, weight: .semibold))
            }
        }
        .foregroundStyle(.white.opacity(0.92))
        .lineLimit(1)
        .fixedSize()
        .id(DayKey.string(clock.now))
        .transition(.opacity)
        .animation(.easeOut(duration: 0.3), value: DayKey.string(clock.now))
    }

    /// 两侧对称时的右翼：星期或农历。
    @ViewBuilder
    private var residentDateRight: some View {
        switch model.prefs.collapsedAccessory {
        case .dateLunar:
            lunarLine(size: 10, color: Color.white.opacity(0.75))
        default:
            Text(weekday)
                .font(.system(size: 10.5, weight: .medium))
                .foregroundStyle(.white.opacity(0.7))
        }
    }

    private var focusClock: some View {
        Text(focus.clockText)
            .font(.system(size: 10.5, weight: .bold, design: .rounded))
            .monospacedDigit()
            .contentTransition(.numericText(countsDown: true))
            .foregroundStyle(.white.opacity(0.92))
            .animation(.easeOut(duration: 0.25), value: focus.clockText)
    }

    private var equalizerColor: Color {
        model.prefs.albumAmbientGlow ? (player.ambientColor ?? .white) : .white
    }

    private func rate(_ symbol: String, _ color: Color, _ value: Double) -> some View {
        HStack(spacing: 2) {
            Image(systemName: symbol)
                .font(.system(size: 7, weight: .bold))
                .foregroundStyle(color)
            Text(ByteFormat.compactRate(value))
                .font(.system(size: leftOnly ? 9 : 10, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .contentTransition(.numericText())
                .foregroundStyle(.white.opacity(0.9))
        }
        .lineLimit(1)
        .animation(.easeOut(duration: 0.25), value: value)
    }

    private func quotaValue(_ snapshot: QuotaSnapshot) -> some View {
        let text = snapshot.rings.first?.valueText ?? snapshot.balances.first?.text ?? "—"
        let low = (snapshot.lowest ?? 100) < 10
        return Text(text)
            .font(.system(size: 10, weight: .bold, design: .rounded))
            .monospacedDigit()
            .contentTransition(.numericText())
            .foregroundStyle(low ? Color.orange : Color.white.opacity(0.9))
            .lineLimit(1)
    }

    /// 真刘海下面什么都看不见，留空；外接屏上的模拟胶囊在中间显示时间。
    @ViewBuilder
    private var center: some View {
        if model.geometry.hasNotch {
            Color.clear
        } else {
            Text(Formatters.time.string(from: clock.now))
                .font(.system(size: 12, weight: .semibold))
                .monospacedDigit()
                .contentTransition(.numericText())
                .foregroundStyle(.white.opacity(0.9))
                .animation(.easeOut(duration: 0.3), value: clock.now)
        }
    }
}

struct PeekRow: View {
    let peek: Peek
    let artwork: NSImage?

    var body: some View {
        HStack(spacing: 10) {
            icon
                .frame(width: 24, height: 24)
            Text(peek.title)
                .font(.system(size: 13, weight: .semibold))
                .lineLimit(1)
            if let progress = peek.progress {
                // 音量这类提示：一条会随数值平滑伸缩的进度条。
                GeometryReader { proxy in
                    ZStack(alignment: .leading) {
                        Capsule().fill(Color.white.opacity(0.16))
                        Capsule().fill(Color.white)
                            .frame(width: max(4, proxy.size.width * CGFloat(min(max(progress, 0), 1))))
                    }
                }
                .frame(height: 5)
                .frame(maxWidth: 150)
                .animation(.spring(response: 0.25, dampingFraction: 0.85), value: progress)
            }
            if let subtitle = peek.subtitle {
                Text(subtitle)
                    .font(.system(size: 12))
                    .foregroundStyle(.white.opacity(0.6))
                    .monospacedDigit()
                    .contentTransition(.numericText())
                    .lineLimit(1)
                    .animation(.easeOut(duration: 0.2), value: subtitle)
            }
            Spacer(minLength: 0)
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 18)
        .padding(.bottom, 4)
    }

    @ViewBuilder
    private var icon: some View {
        switch peek.icon {
        case .artwork:
            ArtworkView(image: artwork, size: 24, corner: 6)
        case .symbol(let name, let color):
            Image(systemName: name)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(color)
                .contentTransition(.symbolEffect(.replace))
                .symbolEffect(.bounce, value: peek.id)
        case .app(let path):
            Image(nsImage: NSWorkspace.shared.icon(forFile: path))
                .resizable()
        }
    }
}

/// 收起时的一行歌词：换句时新句从下方滑入、旧句向上淡出。
struct CollapsedLyricRow: View {
    let text: String
    var alignment: Alignment = .center

    var body: some View {
        ZStack(alignment: alignment) {
            Text(text)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.white.opacity(0.92))
                .lineLimit(1)
                .truncationMode(.tail)
                .id(text)
                .transition(.asymmetric(
                    insertion: AnyTransition.opacity.combined(with: .offset(y: 7)),
                    removal: AnyTransition.opacity.combined(with: .offset(y: -7))
                ))
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: alignment)
        .clipped()
        .animation(Motion.reduced ? .easeInOut(duration: 0.15) : .spring(response: 0.34, dampingFraction: 0.86), value: text)
    }
}

/// 消息应用的图标，可带一个小红点。
struct UnreadAppIcon: View {
    let item: UnreadItem
    let size: CGFloat
    let dot: Bool

    var body: some View {
        ZStack(alignment: .topTrailing) {
            if let icon = AppIconCache.icon(for: item) {
                Image(nsImage: icon)
                    .resizable()
                    .frame(width: size, height: size)
            } else {
                Image(systemName: "bubble.left.fill")
                    .font(.system(size: size * 0.7))
                    .foregroundStyle(.green)
                    .frame(width: size, height: size)
            }
            if dot {
                Circle()
                    .fill(Color.red)
                    .frame(width: 7, height: 7)
                    .overlay(Circle().stroke(Color.black, lineWidth: 1.5))
                    .offset(x: 2, y: -2)
            }
        }
    }
}

/// 未读数红色小胶囊。
struct UnreadCountPill: View {
    let text: String

    var body: some View {
        Text(text)
            .font(.system(size: 11, weight: .bold))
            .monospacedDigit()
            .foregroundStyle(.white)
            .padding(.horizontal, 6)
            .frame(minWidth: 18, minHeight: 18)
            .background(Capsule().fill(Color.red))
            .lineLimit(1)
            .fixedSize()
    }
}

@MainActor
enum AppIconCache {
    private static var cache: [String: NSImage] = [:]

    static func icon(for item: UnreadItem) -> NSImage? {
        if let cached = cache[item.id] { return cached }
        let workspace = NSWorkspace.shared
        guard let url = item.appURL ?? item.bundleID.flatMap({ workspace.urlForApplication(withBundleIdentifier: $0) }) else { return nil }
        let icon = workspace.icon(forFile: url.path)
        cache[item.id] = icon
        return icon
    }
}
