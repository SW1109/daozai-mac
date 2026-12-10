import SwiftUI

/// 展开后的歌词页：同步歌词自动滚动、当前句高亮；纯文本可手动滚动。
struct LyricsPage: View {
    @ObservedObject var lyrics: LyricsService
    @ObservedObject var player: NowPlayingService
    /// 放在「音乐」页右边时用小一号的字。
    var compact = false

    var body: some View {
        if player.current == nil {
            placeholder(symbol: "music.note", title: "没有正在播放的音乐", detail: nil, retry: false)
        } else {
            switch lyrics.state {
            case .idle, .loading:
                VStack(spacing: 8) {
                    ProgressView()
                        .controlSize(.small)
                    Text("正在查找歌词…")
                        .font(.system(size: 12))
                        .foregroundStyle(Color.ink.opacity(0.6))
                }
            case .synced(let content):
                SyncedLyricsView(lyrics: content, index: lyrics.lineIndex, compact: compact, onSeek: { target in
                    player.seek(to: target)
                })
            case .plain(let content):
                PlainLyricsView(lyrics: content, compact: compact)
            case .unavailable(let reason):
                placeholder(symbol: "text.badge.xmark", title: reason, detail: player.current.map { "\($0.displayTitle) · \($0.artist)" }, retry: true)
            }
        }
    }

    private func placeholder(symbol: String, title: String, detail: String?, retry: Bool) -> some View {
        VStack(spacing: 6) {
            Image(systemName: symbol)
                .font(.system(size: compact ? 16 : 20, weight: .semibold))
                .foregroundStyle(Color.ink.opacity(0.5))
            Text(title)
                .font(.system(size: compact ? 11.5 : 13, weight: .semibold))
                .multilineTextAlignment(.center)
            if let detail, !compact {
                Text(detail)
                    .font(.system(size: 11))
                    .foregroundStyle(Color.ink.opacity(0.5))
                    .lineLimit(1)
            }
            if retry {
                Button("重试") { lyrics.retry() }
                    .buttonStyle(.plain)
                    .font(.system(size: 11, weight: .semibold))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
                    .background(Capsule().fill(Color.ink.opacity(0.14)))
            }
        }
    }
}

struct SyncedLyricsView: View {
    let lyrics: Lyrics
    let index: Int?
    var compact = false
    var onSeek: ((TimeInterval) -> Void)? = nil

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView(.vertical, showsIndicators: false) {
                VStack(spacing: 7) {
                    // 上下留白，让第一句和最后一句也能停在中间。
                    Color.clear.frame(height: compact ? 30 : 36)
                    ForEach(Array(lyrics.lines.enumerated()), id: \.offset) { offset, line in
                        let current = offset == index
                        Button {
                            onSeek?(line.t)
                        } label: {
                            Text(line.text.isEmpty ? "♪" : line.text)
                                .font(.system(size: compact ? (current ? 13.5 : 11.5) : (current ? 15 : 13), weight: current ? .bold : .medium))
                                .scaleEffect(current ? 1 : 0.97)
                                .foregroundStyle(Color.ink.opacity(current ? 1 : 0.38))
                                .multilineTextAlignment(.center)
                                .lineLimit(2)
                                .frame(maxWidth: .infinity)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .help("点按跳到这一句")
                        .id(offset)
                    }
                    Color.clear.frame(height: compact ? 30 : 36)
                }
                .padding(.horizontal, compact ? 8 : 0)
                .animation(.easeOut(duration: 0.25), value: index)
            }
            .mask(
                LinearGradient(
                    stops: [
                        .init(color: .clear, location: 0),
                        .init(color: .black, location: 0.22),
                        .init(color: .black, location: 0.78),
                        .init(color: .clear, location: 1),
                    ],
                    startPoint: .top, endPoint: .bottom
                )
            )
            .onAppear { proxy.scrollTo(index ?? 0, anchor: .center) }
            .onChange(of: index) { _, next in
                withAnimation(.easeInOut(duration: 0.35)) {
                    proxy.scrollTo(next ?? 0, anchor: .center)
                }
            }
        }
    }
}

struct PlainLyricsView: View {
    let lyrics: Lyrics
    var compact = false

    var body: some View {
        VStack(spacing: 4) {
            Text(compact ? "纯文本歌词" : "这首歌只有纯文本歌词，无法逐句跟随")
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(Color.ink.opacity(0.4))
            ScrollView(.vertical, showsIndicators: false) {
                VStack(spacing: 6) {
                    ForEach(Array(lyrics.lines.enumerated()), id: \.offset) { _, line in
                        Text(line.text)
                            .font(.system(size: compact ? 11 : 12, weight: .medium))
                            .foregroundStyle(Color.ink.opacity(0.75))
                            .multilineTextAlignment(.center)
                            .frame(maxWidth: .infinity)
                    }
                }
                .padding(.vertical, 6)
            }
        }
    }
}
