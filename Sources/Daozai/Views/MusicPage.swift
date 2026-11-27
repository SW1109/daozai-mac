import SwiftUI

/// 展开后的「音乐」页：左边封面、歌名、进度和播放控制，右边是同步滚动的歌词。
struct MusicPage: View {
    @ObservedObject var player: NowPlayingService
    @ObservedObject var lyrics: LyricsService
    @ObservedObject var volume: VolumeControl
    @ObservedObject var prefs: Preferences

    var body: some View {
        if let track = player.current {
            HStack(spacing: 14) {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 10) {
                        ArtworkView(image: player.artwork, size: 56, corner: 12)
                            .id(track.trackKey)
                            .transition(.opacity.combined(with: .scale(scale: 0.85)))
                            .shadow(color: (player.ambientColor ?? .black).opacity(0.45), radius: 8, y: 3)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(track.displayTitle)
                                .font(.system(size: 13.5, weight: .semibold))
                                .lineLimit(1)
                            Text([track.artist, track.album].filter { !$0.isEmpty }.joined(separator: " · "))
                                .font(.system(size: 11))
                                .foregroundStyle(Color.ink.opacity(0.6))
                                .lineLimit(1)
                            Text(track.player.name)
                                .font(.system(size: 9.5, weight: .medium))
                                .foregroundStyle(Color.ink.opacity(0.38))
                                .lineLimit(1)
                        }
                        .id(track.trackKey)
                        .transition(.opacity.combined(with: .offset(y: 6)))
                    }
                    .animation(.spring(response: 0.4, dampingFraction: 0.82), value: track.trackKey)

                    ProgressRow(track: track, glow: prefs.skin == .fluid ? (player.ambientColor ?? IslandSurface.neutral) : nil) { seconds in
                        player.seek(to: seconds)
                    }

                    if prefs.musicVolumeControl {
                        HStack(spacing: 8) {
                            HStack(spacing: 10) {
                                ControlButton(symbol: "backward.fill", size: 13) { player.send(.previous) }
                                ControlButton(symbol: track.isPlaying ? "pause.fill" : "play.fill", size: 18) { player.send(.playPause) }
                                ControlButton(symbol: "forward.fill", size: 13) { player.send(.next) }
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
                        HStack(spacing: 14) {
                            ControlButton(symbol: "backward.fill", size: 13) { player.send(.previous) }
                            ControlButton(symbol: track.isPlaying ? "pause.fill" : "play.fill", size: 18) { player.send(.playPause) }
                            ControlButton(symbol: "forward.fill", size: 13) { player.send(.next) }
                        }
                        .frame(maxWidth: .infinity)
                    }
                }
                .frame(width: 196)

                LyricsPage(lyrics: lyrics, player: player, compact: true)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.ink.opacity(0.05)))
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
            .padding(.vertical, 4)
        } else {
            EmptyMusicView(player: player)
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
            Button("打开「音乐」") { player.openDefaultPlayer() }
                .buttonStyle(.plain)
                .font(.system(size: 11, weight: .semibold))
                .padding(.horizontal, 10)
                .padding(.vertical, 4)
                .background(Capsule().fill(Color.ink.opacity(0.14)))
        }
    }
}

struct ProgressRow: View {
    let track: NowPlaying
    /// 悬浮云皮肤的追光颜色（封面主色）：已播放的部分带一道渐隐的光尾，头部有一团柔光。
    var glow: Color? = nil
    /// 点击或拖动进度条后跳到的位置（秒）。为 nil 时进度条只显示不可操作。
    var onSeek: ((Double) -> Void)?

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            let position = track.position(at: context.date)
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
                            .onEnded { value in
                                guard track.canSeek, let onSeek, proxy.size.width > 0 else { return }
                                let fraction = min(max(value.location.x / proxy.size.width, 0), 1)
                                onSeek(Double(fraction) * duration)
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
