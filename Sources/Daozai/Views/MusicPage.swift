import SwiftUI

/// 展开后的「音乐」页：支持独立控制展开页内滚动歌词与收起态单行歌词显示。
struct MusicPage: View {
    @ObservedObject var player: NowPlayingService
    @ObservedObject var lyrics: LyricsService
    @ObservedObject var volume: VolumeControl
    @ObservedObject var prefs: Preferences

    private var showLyrics: Bool { prefs.showMusicLyrics }
    private var collapsedLyricsOn: Bool { prefs.collapsedLyricsPlacement != .hidden }

    var body: some View {
        if let track = player.current {
            HStack(spacing: 14) {
                VStack(alignment: .leading, spacing: showLyrics ? 8 : 10) {
                    HStack(spacing: showLyrics ? 10 : 12) {
                        Button {
                            player.openApp(bundleID: track.player.bundleID)
                        } label: {
                            ArtworkView(image: player.artwork, size: showLyrics ? 56 : 64, corner: showLyrics ? 12 : 14)
                                .id(track.trackKey)
                                .transition(.opacity.combined(with: .scale(scale: 0.85)))
                                .shadow(color: (player.ambientColor ?? .black).opacity(0.45), radius: 8, y: 3)
                        }
                        .buttonStyle(.plain)
                        .help("切回 \(track.player.name)")
                        VStack(alignment: .leading, spacing: showLyrics ? 2 : 3) {
                            Text(track.displayTitle)
                                .font(.system(size: showLyrics ? 13.5 : 15, weight: .semibold))
                                .lineLimit(1)
                            Text([track.artist, track.album].filter { !$0.isEmpty }.joined(separator: " · "))
                                .font(.system(size: showLyrics ? 11 : 12))
                                .foregroundStyle(Color.ink.opacity(0.6))
                                .lineLimit(1)
                            HStack(spacing: 6) {
                                Button {
                                    player.openApp(bundleID: track.player.bundleID)
                                } label: {
                                    Text(track.player.name)
                                        .font(.system(size: 9.5, weight: .medium))
                                        .foregroundStyle(Color.ink.opacity(0.55))
                                        .lineLimit(1)
                                        .minimumScaleFactor(0.85)
                                        .padding(.horizontal, 5)
                                        .padding(.vertical, 1.5)
                                        .background(Capsule().fill(Color.ink.opacity(0.08)))
                                        .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                .help("点按打开 \(track.player.name)，右键切换打开其他音乐软件")
                                .contextMenu {
                                    Button("打开「\(track.player.name)」") {
                                        player.openApp(bundleID: track.player.bundleID)
                                    }
                                    if !player.installedMusicApps.isEmpty {
                                        Divider()
                                        ForEach(player.installedMusicApps) { app in
                                            Button {
                                                player.openApp(bundleID: app.bundleID)
                                            } label: {
                                                Text("打开 \(app.name)")
                                            }
                                        }
                                    }
                                }
                                Spacer(minLength: 2)
                                lyricsToggles
                            }
                            .padding(.top, 1)
                        }
                        .id(track.trackKey)
                        .transition(.opacity.combined(with: .offset(y: 6)))
                    }
                    .animation(.spring(response: 0.4, dampingFraction: 0.82), value: track.trackKey)

                    ProgressRow(
                        track: track,
                        player: player,
                        glow: prefs.skin.usesProgressGlow ? (player.ambientColor ?? IslandSurface.neutral) : nil
                    )

                    if prefs.musicVolumeControl {
                        HStack(spacing: showLyrics ? 8 : 14) {
                            HStack(spacing: showLyrics ? 10 : 14) {
                                ControlButton(symbol: "backward.fill", size: showLyrics ? 13 : 14) { player.send(.previous) }
                                ControlButton(symbol: track.isPlaying ? "pause.fill" : "play.fill", size: showLyrics ? 18 : 20) { player.send(.playPause) }
                                ControlButton(symbol: "forward.fill", size: showLyrics ? 13 : 14) { player.send(.next) }
                            }
                            VolumeSlider(volume: volume)
                        }
                        .onAppear {
                            volume.attach(bundleID: track.player.bundleID)
                            volume.appear()
                        }
                        .onDisappear { volume.disappear() }
                        .onChange(of: track.player.bundleID) { _, bundleID in volume.attach(bundleID: bundleID) }
                    } else {
                        HStack(spacing: showLyrics ? 14 : 20) {
                            ControlButton(symbol: "backward.fill", size: showLyrics ? 13 : 15) { player.send(.previous) }
                            ControlButton(symbol: track.isPlaying ? "pause.fill" : "play.fill", size: showLyrics ? 18 : 21) { player.send(.playPause) }
                            ControlButton(symbol: "forward.fill", size: showLyrics ? 13 : 15) { player.send(.next) }
                        }
                        .frame(maxWidth: .infinity)
                    }
                }
                .frame(maxWidth: showLyrics ? 198 : 352)

                if showLyrics {
                    LyricsPage(lyrics: lyrics, player: player, compact: true)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.ink.opacity(0.05)))
                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                        .transition(.opacity.combined(with: .move(edge: .trailing)))
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .padding(.vertical, 4)
            .animation(Motion.page, value: showLyrics)
        } else {
            EmptyMusicView(player: player)
        }
    }

    /// 歌词双控按钮：左侧切换展开音乐页内的歌词区，右侧快捷开关收起态岛上单行歌词（右键可切换显示位置）。
    private var lyricsToggles: some View {
        HStack(spacing: 4) {
            Button {
                withAnimation(Motion.page) { prefs.showMusicLyrics.toggle() }
            } label: {
                Text("词")
                    .font(.system(size: 9.5, weight: .semibold))
                    .foregroundStyle(Color.ink.opacity(showLyrics ? 0.96 : 0.45))
                    .frame(width: 20, height: 17)
                    .background(Capsule().fill(Color.ink.opacity(showLyrics ? 0.18 : 0.06)))
                    .contentShape(Rectangle())
            }
            .buttonStyle(PressScaleStyle())
            .accessibilityLabel(showLyrics ? "隐藏音乐页歌词" : "显示音乐页歌词")
            .help(showLyrics ? "页内歌词：显示中（点按隐藏）" : "页内歌词：已隐藏（点按显示）")

            Button {
                withAnimation(Motion.page) { prefs.toggleCollapsedLyrics() }
            } label: {
                Image(systemName: collapsedLyricsOn ? "menubar.rectangle" : "rectangle.slash")
                    .font(.system(size: 9.5, weight: .semibold))
                    .foregroundStyle(Color.ink.opacity(collapsedLyricsOn ? 0.96 : 0.45))
                    .frame(width: 22, height: 17)
                    .background(Capsule().fill(Color.ink.opacity(collapsedLyricsOn ? 0.18 : 0.06)))
                    .contentShape(Rectangle())
            }
            .buttonStyle(PressScaleStyle())
            .accessibilityLabel(collapsedLyricsOn ? "关闭收起态单行歌词" : "开启收起态单行歌词")
            .help(collapsedLyricsHelp)
            .contextMenu {
                ForEach(CollapsedLyricsPlacement.allCases) { placement in
                    Button {
                        prefs.collapsedLyricsPlacement = placement
                    } label: {
                        if prefs.collapsedLyricsPlacement == placement {
                            Label(placement.title, systemImage: "checkmark")
                        } else {
                            Text(placement.title)
                        }
                    }
                }
            }
        }
    }

    private var collapsedLyricsHelp: String {
        if prefs.minimalIsland {
            return "岛上单行歌词：极简模式已暂停显示"
        }
        switch prefs.collapsedLyricsPlacement {
        case .menuBarLeft: return "岛上单行歌词：菜单栏左侧（点按关闭，右键切换位置）"
        case .belowNotch: return "岛上单行歌词：刘海下方（点按关闭，右键切换位置）"
        case .hidden: return "岛上单行歌词：已关闭（点按开启，右键选择位置）"
        }
    }
}

/// 小音量条：点喇叭静音，点击或拖动调节，滚轮微调。
struct VolumeSlider: View {
    @ObservedObject var volume: VolumeControl

    private var symbol: String {
        if volume.muted || volume.level <= 0.001 { return "speaker.slash.fill" }
        if volume.level < 0.34 { return "speaker.wave.1.fill" }
        if volume.level < 0.67 { return "speaker.wave.2.fill" }
        return "speaker.wave.3.fill"
    }

    var body: some View {
        HStack(spacing: 5) {
            Button { volume.toggleMute() } label: {
                Image(systemName: symbol)
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(Color.ink.opacity(0.7))
                    .frame(width: 16, height: 18)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(volume.target.label + (volume.muted ? "（已静音）" : "：\(Int((volume.level * 100).rounded()))%"))

            GeometryReader { proxy in
                let shown = volume.muted ? 0 : volume.level
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.ink.opacity(0.18)).frame(height: 4)
                    Capsule().fill(Color.ink.opacity(0.85))
                        .frame(width: max(proxy.size.width * CGFloat(shown), 0), height: 4)
                }
                .frame(maxHeight: .infinity)
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { value in
                            guard proxy.size.width > 0 else { return }
                            volume.set(Double(value.location.x / proxy.size.width), final: false)
                        }
                        .onEnded { value in
                            guard proxy.size.width > 0 else { return }
                            volume.set(Double(value.location.x / proxy.size.width), final: true)
                        }
                )
            }
            .frame(height: 16)
        }
        .opacity(volume.available ? 1 : 0.4)
        .disabled(!volume.available)
    }
}

struct EmptyMusicView: View {
    @ObservedObject var player: NowPlayingService

    var body: some View {
        VStack(spacing: 6) {
            Image(systemName: "music.note.list")
                .font(.system(size: 22, weight: .semibold))
                .foregroundStyle(Color.ink.opacity(0.5))
            Text("没有正在播放的音乐")
                .font(.system(size: 13, weight: .semibold))
            if let error = player.lastError {
                Text(error)
                    .font(.system(size: 11))
                    .foregroundStyle(.orange)
                    .multilineTextAlignment(.center)
                    .lineLimit(2)
            } else {
                Text(player.adapterUsable ? "支持网易云、QQ 音乐、Spotify、「音乐」和浏览器等" : "当前只支持「音乐」与 Spotify")
                    .font(.system(size: 11))
                    .foregroundStyle(Color.ink.opacity(0.5))
            }
            if player.installedMusicApps.isEmpty {
                Button("打开「音乐」") { player.openDefaultPlayer() }
                    .buttonStyle(.plain)
                    .font(.system(size: 11, weight: .semibold))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
                    .background(Capsule().fill(Color.ink.opacity(0.14)))
            } else {
                let shown = Array(player.installedMusicApps.prefix(4))
                let extras = Array(player.installedMusicApps.dropFirst(4))
                HStack(spacing: 6) {
                    ForEach(shown) { app in
                        Button {
                            player.openApp(bundleID: app.bundleID)
                        } label: {
                            HStack(spacing: 4) {
                                Image(nsImage: NSWorkspace.shared.icon(forFile: app.url.path))
                                    .resizable()
                                    .interpolation(.high)
                                    .frame(width: 14, height: 14)
                                Text(app.name)
                                    .lineLimit(1)
                            }
                            .font(.system(size: 11, weight: .medium))
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(Capsule().fill(Color.ink.opacity(0.13)))
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(PressScaleStyle())
                        .help("打开 \(app.name)")
                    }
                    if !extras.isEmpty {
                        Menu {
                            ForEach(extras) { app in
                                Button("打开 \(app.name)") {
                                    player.openApp(bundleID: app.bundleID)
                                }
                            }
                        } label: {
                            HStack(spacing: 2) {
                                Text("更多")
                                Image(systemName: "chevron.down")
                                    .font(.system(size: 8.5, weight: .bold))
                            }
                            .font(.system(size: 11, weight: .medium))
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(Capsule().fill(Color.ink.opacity(0.1)))
                        }
                        .menuStyle(.borderlessButton)
                        .fixedSize()
                    }
                }
                .padding(.top, 2)
            }
        }
    }
}

struct ProgressRow: View {
    let track: NowPlaying
    @ObservedObject var player: NowPlayingService
    /// 悬浮云/流光皮肤的追光颜色（封面主色）：已播放的部分带一道渐隐的光尾，头部有一团柔光。
    var glow: Color? = nil

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            let position = player.displayedPosition(for: track, at: context.date)
            let duration = track.duration ?? 0
            HStack(spacing: 8) {
                Text(Formatters.duration(position))
                    .frame(width: 34, alignment: .leading)
                GeometryReader { proxy in
                    ZStack(alignment: .leading) {
                        Capsule().fill(Color.ink.opacity(0.18))
                            .frame(height: 4)
                        let filled = proxy.size.width * Self.fraction(position, duration)
                        if let glow {
                            Capsule()
                                .fill(LinearGradient(colors: [glow.opacity(0.12), glow.opacity(0.55), Color.white.opacity(0.95)],
                                                     startPoint: .leading, endPoint: .trailing))
                                .frame(width: filled, height: 4)
                            Circle()
                                .fill(glow.opacity(0.9))
                                .frame(width: 12, height: 12)
                                .blur(radius: 5)
                                .offset(x: max(filled - 6, 0))
                                .allowsHitTesting(false)
                        } else {
                            Capsule().fill(Color.ink.opacity(0.85))
                                .frame(width: filled, height: 4)
                        }
                    }
                    .frame(maxHeight: .infinity)
                    // 进度条只有 4pt 高，点击区域放大到整行。
                    .contentShape(Rectangle())
                    .gesture(
                        DragGesture(minimumDistance: 0)
                            .onChanged { value in
                                guard track.canSeek, proxy.size.width > 0 else { return }
                                let fraction = min(max(value.location.x / proxy.size.width, 0), 1)
                                player.updateScrub(seconds: Double(fraction) * duration)
                            }
                            .onEnded { value in
                                guard track.canSeek, proxy.size.width > 0 else {
                                    player.updateScrub(seconds: nil)
                                    return
                                }
                                let fraction = min(max(value.location.x / proxy.size.width, 0), 1)
                                player.seek(to: Double(fraction) * duration)
                            }
                    )
                }
                .frame(height: 14)
                Text(Formatters.duration(duration > 0 ? duration : nil))
                    .frame(width: 34, alignment: .trailing)
            }
            .font(.system(size: 10, weight: .medium))
            .monospacedDigit()
            .foregroundStyle(Color.ink.opacity(0.55))
        }
    }

    private static func fraction(_ position: Double?, _ duration: Double) -> CGFloat {
        guard let position, duration > 0 else { return 0 }
        return CGFloat(min(max(position / duration, 0), 1))
    }
}
