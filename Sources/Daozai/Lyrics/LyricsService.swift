import Combine
import Foundation

/// 当前歌曲的歌词：切歌时自动查找，播放时按进度算出当前行。
@MainActor
final class LyricsService: ObservableObject {
    enum State: Equatable {
        case idle
        case loading
        case synced(Lyrics)
        case plain(Lyrics)
        case unavailable(String)

        var lyrics: Lyrics? {
            switch self {
            case .synced(let lyrics), .plain(let lyrics): return lyrics
            default: return nil
            }
        }
    }

    @Published private(set) var state: State = .idle
    /// 同步歌词的当前行号。
    @Published private(set) var lineIndex: Int?
    /// 收起时刘海下方显示的那一行：只在播放同步歌词时有值，间奏显示「♪」。
    @Published private(set) var collapsedLine: String?

    /// 歌词比播放位置略微提前，跟唱时更自然。
    static let lead: TimeInterval = 0.25

    private weak var player: NowPlayingService?
    private var cancellables = Set<AnyCancellable>()
    private var task: Task<Void, Never>?
    private var timer: Timer?
    private var trackKey: String?

    func start(player: NowPlayingService) {
        self.player = player
        player.$current
            .receive(on: RunLoop.main)
            .sink { [weak self] track in self?.trackChanged(track) }
            .store(in: &cancellables)

        let timer = Timer(timeInterval: 0.2, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        timer.tolerance = 0.05
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    func stop() {
        cancellables.removeAll()
        task?.cancel()
        timer?.invalidate()
        timer = nil
    }

    /// 手动重试：跳过「近期已确认没有歌词」的记录，真正重新联网。
    func retry() {
        guard let track = player?.current else { return }
        load(track, manual: true)
    }

    private func trackChanged(_ track: NowPlaying?) {
        guard let track else {
            trackKey = nil
            task?.cancel()
            state = .idle
            updateLine()
            return
        }
        // 只看歌名、歌手：同一首歌暂停 / 继续、换播放来源不重新查。
        let key = "\(track.title)|\(track.artist)"
        if key != trackKey {
            trackKey = key
            load(track, manual: false)
        }
        updateLine()
    }

    private func load(_ track: NowPlaying, manual: Bool) {
        task?.cancel()
        state = .loading
        lineIndex = nil
        let key = trackKey
        let fetcher = LyricsFetcher(skipNegativeCache: manual)
        let title = track.title, artist = track.artist, duration = track.duration ?? 0

        task = Task { [weak self] in
            let result = await fetcher.fetch(track: title, artist: artist, duration: duration)
            guard !Task.isCancelled else { return }
            guard let self, self.trackKey == key else { return }
            switch result {
            case .success(let lyrics) where lyrics.synced:
                self.state = .synced(lyrics)
            case .success(let lyrics) where !lyrics.isEmpty:
                self.state = .plain(lyrics)
            case .success:
                self.state = .unavailable(LyricsError.notFound.label)
            case .failure(let error):
                self.state = .unavailable(error.label)
            }
            self.updateLine()
        }
    }

    private func tick() {
        guard case .synced = state else { return }
        updateLine()
    }

    private func updateLine() {
        guard case .synced(let lyrics) = state,
              let track = player?.current,
              let position = track.position(at: Date().addingTimeInterval(Self.lead)) else {
            if lineIndex != nil { lineIndex = nil }
            if collapsedLine != nil { collapsedLine = nil }
            return
        }
        let index = lyrics.index(at: position)
        if index != lineIndex { lineIndex = index }

        var line: String?
        if track.isPlaying {
            let text = index.map { lyrics.lines[$0].text.trimmingCharacters(in: .whitespaces) } ?? ""
            line = text.isEmpty ? "♪" : text
        }
        if line != collapsedLine { collapsedLine = line }
    }
}
