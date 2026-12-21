import AppKit
import Combine
import SwiftUI

/// 播放这首歌的应用。浏览器经由 WebKit 等辅助进程播放时，取其父应用。
struct PlayerApp: Equatable {
    var bundleID: String
    var name: String

    @MainActor
    static func resolve(_ bundleID: String) -> PlayerApp {
        PlayerApp(bundleID: bundleID, name: AppNames.name(for: bundleID))
    }
}

/// 数据从哪里读来，决定控制命令发往哪里。
enum TrackOrigin: Equatable {
    case mediaRemote
    case appleScript(MediaSource)
}

/// 只在通用接口不可用时使用的后备来源。
enum MediaSource: String, CaseIterable {
    case appleMusic
    case spotify

    var bundleID: String {
        switch self {
        case .appleMusic: return "com.apple.Music"
        case .spotify: return "com.spotify.client"
        }
    }

    /// AppleScript 里的应用名。
    var scriptName: String {
        switch self {
        case .appleMusic: return "Music"
        case .spotify: return "Spotify"
        }
    }

    /// 播放器变化时广播的系统通知（无需任何权限即可接收）。
    var notificationName: Notification.Name {
        switch self {
        case .appleMusic: return Notification.Name("com.apple.Music.playerInfo")
        case .spotify: return Notification.Name("com.spotify.client.PlaybackStateChanged")
        }
    }
}

struct NowPlaying: Equatable {
    var player: PlayerApp
    var origin: TrackOrigin
    var title: String
    var artist: String
    var album: String
    var isPlaying: Bool
    /// 秒
    var duration: Double?
    /// `sampledAt` 时刻的播放位置（秒）
    var position: Double?
    var sampledAt: Date
    var playbackRate: Double = 1
    var artworkURL: URL?

    var trackKey: String { "\(player.bundleID)|\(title)|\(artist)|\(album)" }
    var displayTitle: String { title.isEmpty ? "未知歌曲" : title }
    var canSeek: Bool { (duration ?? 0) > 0 && position != nil }

    /// 按采样时刻外推当前位置，避免频繁询问播放器。
    func position(at date: Date) -> Double? {
        guard let position else { return nil }
        let rate = playbackRate > 0 ? playbackRate : 1
        let value = isPlaying ? position + date.timeIntervalSince(sampledAt) * rate : position
        if let duration, duration > 0 {
            return min(max(value, 0), duration)
        }
        return max(value, 0)
    }
}

enum Transport {
    case playPause
    case next
    case previous
}

/// 拖动进度防回弹与切歌进度归零保护（对应上游 PR #162）：
/// 1. 拖动进度松手后，短时保留目标进度并顺滑外推，等播放器上报接近目标后再接回真实进度；
/// 2. 点击上一首/下一首时，立即将进度归零，避免切歌瞬间短暂弹回上一首的进度。
struct PlaybackProgressGuard: Equatable {
    struct SeekHold: Equatable {
        var trackKey: String
        var target: Double
        var setAt: Date
    }

    struct SwitchHold: Equatable {
        var fromKey: String
        var setAt: Date
    }

    static let seekHoldDuration: TimeInterval = 2.2
    static let switchHoldDuration: TimeInterval = 1.8
    static let syncTolerance: TimeInterval = 1.8

    var seekHold: SeekHold?
    var switchHold: SwitchHold?

    mutating func beginSeek(trackKey: String, target: Double, now: Date) {
        switchHold = nil
        seekHold = SeekHold(trackKey: trackKey, target: max(0, target), setAt: now)
    }

    mutating func beginSwitch(fromKey: String, now: Date) {
        seekHold = nil
        switchHold = SwitchHold(fromKey: fromKey, setAt: now)
    }

    mutating func clear() {
        seekHold = nil
        switchHold = nil
    }

    mutating func reconcile(_ track: inout NowPlaying, now: Date) {
        if let hold = switchHold {
            if track.trackKey != hold.fromKey || now.timeIntervalSince(hold.setAt) >= Self.switchHoldDuration {
                switchHold = nil
            } else {
                track.position = 0
                track.sampledAt = hold.setAt
                return
            }
        }
        if let hold = seekHold {
            let elapsed = now.timeIntervalSince(hold.setAt)
            if track.trackKey != hold.trackKey || elapsed >= Self.seekHoldDuration {
                seekHold = nil
                return
            }
            let rate = track.playbackRate > 0 ? track.playbackRate : 1
            var expected = track.isPlaying ? hold.target + max(0, elapsed) * rate : hold.target
            if let duration = track.duration, duration > 0 {
                expected = min(max(expected, 0), duration)
            }
            if let reported = track.position(at: now), abs(reported - expected) <= Self.syncTolerance {
                seekHold = nil
            } else {
                track.position = hold.target
                track.sampledAt = hold.setAt
            }
        }
    }
}

/// 正在播放。
///
/// 主来源是通用播放器接口（MediaRemoteAdapter）：网易云、QQ 音乐、Spotify、「音乐」、浏览器都能读到，
/// 不需要任何权限。接口不可用时（文件缺失、系统更新后失效）退回第一阶段的做法：
/// 「音乐」和 Spotify 的系统广播 + AppleScript（需要「自动化」权限）。
@MainActor
final class NowPlayingService: ObservableObject {
    @Published private(set) var current: NowPlaying?
    @Published private(set) var artwork: NSImage?
    @Published private(set) var ambientColor: Color?
    @Published private(set) var lastError: String?
    @Published private(set) var adapterStatus: MediaRemoteAdapter.Status = .starting
    /// 用户正在拖动进度条时的临时预览位置（秒）；松手后清空并执行真正跳转。
    @Published private(set) var scrubbingSeconds: Double?
    /// 本机探测到的常用音乐软件列表。
    @Published private(set) var installedMusicApps: [MusicAppItem] = []

    static let lastPlayerDefaultsKey = "lastMusicPlayerBundleID"
    /// 最近一次播放成功的音乐软件 bundleID（忽略浏览器）。
    private(set) var lastPlayerBundleID: String = UserDefaults.standard.string(forKey: NowPlayingService.lastPlayerDefaultsKey) ?? ""

    private let adapter = MediaRemoteAdapter()
    private var progressGuard = PlaybackProgressGuard()
    private var scrubbingTrackKey: String?
    private var adapterTrack: NowPlaying?
    private var adapterArtwork: NSImage?
    private var adapterArtworkSignature = ""

    private var legacyTrack: NowPlaying?
    private var legacyArtwork: NSImage?
    private var legacyArtworkKey: String?
    private var legacyArtworkIsPlaceholder = true

    // 封面兜底：播放器没给封面（电台、部分网页播放）时，按歌名和歌手在网易云找一张（对应岛仔 cover_search.rs）。
    private var coverKey: String?
    private var coverImage: NSImage?
    private var coverAttempts = 0
    private var coverTask: Task<Void, Never>?
    private var refreshing = false
    private var refreshQueued = false
    private var startedAt = Date()

    private var distributedObservers: [NSObjectProtocol] = []
    private var workspaceObservers: [NSObjectProtocol] = []

    /// 通用接口没有被判定为不可用（启动中、等待播放都算可用）。
    var adapterUsable: Bool {
        if case .unavailable = adapterStatus { return false }
        return true
    }

    var sourceSummary: String {
        switch adapterStatus {
        case .running: return "通用播放器接口（网易云、QQ 音乐、Spotify、「音乐」、浏览器等）"
        case .starting: return "通用播放器接口（等待播放）"
        case .unavailable(let reason): return "仅「音乐」与 Spotify（\(reason)）"
        }
    }

    func start() {
        startedAt = Date()
        refreshInstalledMusicApps()

        adapter.onStatus = { [weak self] status in
            MainActor.assumeIsolated { self?.adapterStatusChanged(status) }
        }
        adapter.onState = { [weak self] state in
            MainActor.assumeIsolated { self?.applyAdapter(state) }
        }
        adapter.start()

        let center = DistributedNotificationCenter.default()
        for source in MediaSource.allCases {
            let token = center.addObserver(forName: source.notificationName, object: nil, queue: .main) { [weak self] note in
                let info = note.userInfo ?? [:]
                MainActor.assumeIsolated { self?.applyLegacy(info: info, from: source) }
            }
            distributedObservers.append(token)
        }

        let workspace = NSWorkspace.shared.notificationCenter
        workspaceObservers.append(workspace.addObserver(
            forName: NSWorkspace.didTerminateApplicationNotification, object: nil, queue: .main
        ) { [weak self] note in
            let bundleID = (note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?.bundleIdentifier
            MainActor.assumeIsolated { self?.playerTerminated(bundleID: bundleID) }
        })

        // 给通用接口一点启动时间：它能读到的话，就不必弹出「自动化」授权。
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) { [weak self] in
            MainActor.assumeIsolated {
                guard let self, self.legacyAllowed, !self.runningLegacySources().isEmpty else { return }
                self.refresh()
            }
        }
    }

    // MARK: - 封面兜底

    private static func coverKey(_ track: NowPlaying) -> String { "\(track.title)|\(track.artist)" }

    /// 播放器没有给封面（显示的是应用图标或占位图）。
    private func artworkMissing(_ track: NowPlaying) -> Bool {
        switch track.origin {
        case .mediaRemote: return adapterArtwork == nil
        case .appleScript: return legacyArtworkIsPlaceholder
        }
    }

    /// 先等 4 秒给播放器自己的封面；找不到 30 秒后再试一次，每首歌最多两次。
    private func scheduleCover(for track: NowPlaying) {
        let key = Self.coverKey(track)
        if coverKey != key {
            coverTask?.cancel()
            coverTask = nil
            coverKey = key
            coverImage = nil
            coverAttempts = 0
        }
        guard coverImage == nil, coverTask == nil, coverAttempts < 2,
              !track.title.isEmpty, !track.artist.isEmpty || (track.duration ?? 0) > 0 else { return }
        let delay: UInt64 = coverAttempts == 0 ? 4 : 30
        coverAttempts += 1
        let title = track.title, artist = track.artist, duration = track.duration ?? 0
        coverTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: delay * 1_000_000_000)
            guard !Task.isCancelled else { return }
            guard let self, self.coverKey == key, let current = self.current, Self.coverKey(current) == key, self.artworkMissing(current) else {
                self?.coverTask = nil
                return
            }
            let image = await CoverSearch.find(title: title, artist: artist, duration: duration)
            guard !Task.isCancelled, self.coverKey == key else { return }
            self.coverTask = nil
            if let image { self.coverImage = image }
            self.recompute()
        }
    }

    func stop() {
        coverTask?.cancel()
        adapter.stop()
        distributedObservers.forEach { DistributedNotificationCenter.default().removeObserver($0) }
        distributedObservers.removeAll()
        workspaceObservers.forEach { NSWorkspace.shared.notificationCenter.removeObserver($0) }
        workspaceObservers.removeAll()
    }

    /// 只有通用接口不可用、或者它没读到任何播放时，才去问 AppleScript。
    private var legacyAllowed: Bool {
        switch adapterStatus {
        case .unavailable: return true
        case .starting: return Date().timeIntervalSince(startedAt) > 5 && adapterTrack == nil
        case .running: return adapterTrack == nil
        }
    }

    // MARK: - 选择要显示的来源

    private func recompute() {
        let chosen: NowPlaying?
        switch (adapterTrack, legacyTrack) {
        case let (a?, l?):
            // 正在播放的优先；都在播放或都暂停时用通用接口的（信息更全）。
            chosen = (!a.isPlaying && l.isPlaying) ? l : a
        case let (a?, nil):
            chosen = a
        case let (nil, l?):
            chosen = l
        case (nil, nil):
            chosen = nil
        }

        if current != chosen {
            if current?.trackKey != chosen?.trackKey {
                scrubbingSeconds = nil
                scrubbingTrackKey = nil
            }
            current = chosen
        }
        if let bundleID = chosen?.player.bundleID,
           Self.knownMusicBundleIDs.contains(bundleID),
           lastPlayerBundleID != bundleID {
            lastPlayerBundleID = bundleID
            UserDefaults.standard.set(bundleID, forKey: Self.lastPlayerDefaultsKey)
        }
        var image: NSImage?
        switch chosen?.origin {
        case .mediaRemote?: image = adapterArtwork ?? chosen.flatMap { AppNames.icon(for: $0.player.bundleID) }
        case .appleScript?: image = legacyArtwork
        case nil: image = nil
        }
        if let chosen, artworkMissing(chosen) {
            if coverKey == Self.coverKey(chosen), let coverImage {
                image = coverImage
            } else {
                scheduleCover(for: chosen)
            }
        }
        if artwork !== image {
            artwork = image
            ambientColor = (chosen?.isPlaying == true) ? image.flatMap(ArtworkPalette.dominantColor(from:)) : nil
        } else if chosen?.isPlaying != true, ambientColor != nil {
            ambientColor = nil
        } else if chosen?.isPlaying == true, ambientColor == nil, let image {
            ambientColor = ArtworkPalette.dominantColor(from: image)
        }
    }

    // MARK: - 通用接口

    private func adapterStatusChanged(_ status: MediaRemoteAdapter.Status) {
        guard status != adapterStatus else { return }
        adapterStatus = status
        if case .unavailable = status, !runningLegacySources().isEmpty {
            refresh()
        }
    }

    private func applyAdapter(_ state: [String: Any]) {
        guard let title = state["title"] as? String, !title.isEmpty else {
            if adapterTrack != nil {
                adapterTrack = nil
                adapterArtwork = nil
                adapterArtworkSignature = ""
                recompute()
            }
            return
        }

        let bundleID = (state["parentApplicationBundleIdentifier"] as? String).flatMap { $0.isEmpty ? nil : $0 }
            ?? (state["bundleIdentifier"] as? String) ?? ""
        func seconds(_ key: String) -> Double? {
            (state[key] as? NSNumber).map { $0.doubleValue / 1_000_000 }
        }
        var sampledAt = Date()
        if let epoch = seconds("timestampEpochMicros"), epoch > 0 {
            sampledAt = min(Date(timeIntervalSince1970: epoch), Date())
        }

        var track = NowPlaying(
            player: PlayerApp.resolve(bundleID),
            origin: .mediaRemote,
            title: title,
            artist: state["artist"] as? String ?? "",
            album: state["album"] as? String ?? "",
            isPlaying: state["playing"] as? Bool ?? false,
            duration: seconds("durationMicros"),
            position: seconds("elapsedTimeMicros"),
            sampledAt: sampledAt
        )
        if let rate = (state["playbackRate"] as? NSNumber)?.doubleValue, rate > 0 {
            track.playbackRate = rate
        }

        // 封面是几百 KB 的 base64，只在变化时解码。
        if let encoded = state["artworkData"] as? String, !encoded.isEmpty {
            let signature = "\(encoded.count)|\(encoded.prefix(64))|\(encoded.suffix(64))"
            if signature != adapterArtworkSignature {
                adapterArtworkSignature = signature
                adapterArtwork = Data(base64Encoded: encoded, options: .ignoreUnknownCharacters).flatMap(NSImage.init(data:))
            }
        } else if adapterTrack?.trackKey != track.trackKey {
            adapterArtwork = nil
            adapterArtworkSignature = ""
        }

        progressGuard.reconcile(&track, now: Date())
        if track != adapterTrack {
            adapterTrack = track
        }
        recompute()
    }

    // MARK: - 控制

    /// 返回用于界面渲染的当前秒数（拖动中优先返回手指位置，避免拖动过程回跳）。
    func displayedPosition(for track: NowPlaying, at date: Date) -> Double? {
        if let scrubbingSeconds, scrubbingTrackKey == track.trackKey {
            return scrubbingSeconds
        }
        return track.position(at: date)
    }

    func updateScrub(seconds: Double?) {
        guard let seconds, let track = current, track.canSeek else {
            if scrubbingSeconds != nil { scrubbingSeconds = nil }
            scrubbingTrackKey = nil
            return
        }
        let clamped = min(max(seconds, 0), track.duration ?? seconds)
        scrubbingTrackKey = track.trackKey
        scrubbingSeconds = clamped
    }

    func send(_ command: Transport) {
        guard let track = current else {
            openDefaultPlayer()
            return
        }

        let now = Date()
        // 先在界面上切换，按钮反馈不等播放器。
        switch command {
        case .playPause:
            var optimistic = track
            optimistic.position = track.position(at: now)
            optimistic.sampledAt = now
            optimistic.isPlaying.toggle()
            if track.origin == .mediaRemote { adapterTrack = optimistic } else { legacyTrack = optimistic }
            recompute()
        case .next, .previous:
            // 切歌时进度立即归零，避免短暂残留上一首的进度条位置。
            scrubbingSeconds = nil
            scrubbingTrackKey = nil
            progressGuard.beginSwitch(fromKey: track.trackKey, now: now)
            var optimistic = track
            optimistic.position = 0
            optimistic.sampledAt = now
            if track.origin == .mediaRemote { adapterTrack = optimistic } else { legacyTrack = optimistic }
            recompute()
        }

        switch track.origin {
        case .mediaRemote:
            let mapped: MediaRemoteAdapter.Command
            switch command {
            case .playPause: mapped = .togglePlayPause
            case .next: mapped = .nextTrack
            case .previous: mapped = .previousTrack
            }
            adapter.send(mapped) { [weak self] ok in
                guard !ok else { return }
                MainActor.assumeIsolated { self?.lastError = "「\(track.player.name)」不支持这个操作" }
            }
        case .appleScript(let source):
            let verb: String
            switch command {
            case .playPause: verb = "playpause"
            case .next: verb = "next track"
            case .previous: verb = "previous track"
            }
            runLegacyCommand("tell application \"\(source.scriptName)\" to \(verb)", source: source)
        }
    }

    func seek(to seconds: Double) {
        guard var track = current, track.canSeek else { return }
        let now = Date()
        let target = min(max(seconds, 0), track.duration ?? seconds)
        scrubbingSeconds = nil
        scrubbingTrackKey = nil
        progressGuard.beginSeek(trackKey: track.trackKey, target: target, now: now)
        track.position = target
        track.sampledAt = now
        switch track.origin {
        case .mediaRemote:
            adapterTrack = track
            adapter.seek(to: target)
        case .appleScript(let source):
            legacyTrack = track
            runLegacyCommand("tell application \"\(source.scriptName)\" to set player position to \(target)", source: source)
        }
        recompute()
    }

    /// 常用 macOS 音乐软件探测清单（按国内常见优先级排序）。
    static let musicAppCatalog: [(bundleID: String, name: String)] = [
        ("com.netease.163music", "网易云音乐"),
        ("com.tencent.QQMusicMac", "QQ音乐"),
        ("com.luna.music", "汽水音乐"),
        ("com.bytedance.music", "汽水音乐"),
        ("com.kugou.mac.kugou", "酷狗音乐"),
        ("cn.kuwo.KuwoMusic", "酷我音乐"),
        ("com.spotify.client", "Spotify"),
        ("com.qier222.yesplaymusic", "YesPlayMusic"),
        ("cn.toside.music.desktop", "落雪音乐"),
        ("com.listen1.listen1", "Listen 1"),
        (MediaSource.appleMusic.bundleID, "音乐"),
    ]

    static let knownMusicBundleIDs: Set<String> = Set(musicAppCatalog.map(\.bundleID))

    func refreshInstalledMusicApps() {
        var seen = Set<String>()
        var found: [MusicAppItem] = []
        for entry in Self.musicAppCatalog {
            guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: entry.bundleID) else { continue }
            guard seen.insert(entry.bundleID).inserted else { continue }
            let resolvedName = AppNames.name(for: entry.bundleID)
            found.append(MusicAppItem(bundleID: entry.bundleID, name: resolvedName, url: url))
        }
        if found != installedMusicApps {
            installedMusicApps = found
        }
    }

    /// 供纯逻辑单测与实际打开复用：按「用户指定 → 上次播放 → 首个非 Apple Music → Apple Music」挑选默认播放器。
    static func resolveDefaultPlayerBundleID(
        installed: [String],
        preferredBundleID: String,
        lastPlayedBundleID: String
    ) -> String {
        let set = Set(installed)
        if !preferredBundleID.isEmpty, set.contains(preferredBundleID) { return preferredBundleID }
        if !lastPlayedBundleID.isEmpty, set.contains(lastPlayedBundleID) { return lastPlayedBundleID }
        if let thirdParty = installed.first(where: { $0 != MediaSource.appleMusic.bundleID }) {
            return thirdParty
        }
        if set.contains(MediaSource.appleMusic.bundleID) { return MediaSource.appleMusic.bundleID }
        return installed.first ?? MediaSource.appleMusic.bundleID
    }

    func openApp(bundleID: String) {
        guard !bundleID.isEmpty,
              let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else { return }
        NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
    }

    func openDefaultPlayer(preferredBundleID: String = "") {
        if installedMusicApps.isEmpty { refreshInstalledMusicApps() }
        let preferred = preferredBundleID.isEmpty
            ? (UserDefaults.standard.string(forKey: "preferredMusicApp") ?? "")
            : preferredBundleID
        let target = Self.resolveDefaultPlayerBundleID(
            installed: installedMusicApps.map(\.bundleID),
            preferredBundleID: preferred,
            lastPlayedBundleID: lastPlayerBundleID
        )
        openApp(bundleID: target)
    }

    private func runLegacyCommand(_ script: String, source: MediaSource) {
        Task {
            let result = await AppleScriptRunner.run(script)
            if case .failure(let failure) = result {
                lastError = Self.friendly(failure, source: source)
            }
            try? await Task.sleep(nanoseconds: 450_000_000)
            refresh()
        }
    }

    // MARK: - 后备来源：「音乐」与 Spotify

    /// 用 AppleScript 读一次准确状态。只询问已经在运行的播放器 —— 对未运行的应用发 AppleScript 会把它启动起来。
    func refresh() {
        guard legacyAllowed else { return }
        if refreshing {
            refreshQueued = true
            return
        }
        let running = runningLegacySources()
        guard !running.isEmpty else {
            if legacyTrack != nil { clearLegacy() }
            return
        }
        let preferred: MediaSource?
        if case .appleScript(let source)? = legacyTrack?.origin { preferred = source } else { preferred = nil }
        let order = running.filter { $0 == preferred } + running.filter { $0 != preferred }

        refreshing = true
        Task {
            var best: NowPlaying?
            var failure: String?
            for source in order {
                switch await AppleScriptRunner.run(Self.queryScript(for: source)) {
                case .success(let output):
                    if let track = Self.parse(output, source: source),
                       best == nil || (track.isPlaying && best?.isPlaying != true) {
                        best = track
                    }
                case .failure(let error):
                    failure = Self.friendly(error, source: source)
                }
                if best?.isPlaying == true { break }
            }

            refreshing = false
            lastError = failure
            if var best {
                progressGuard.reconcile(&best, now: Date())
                legacyTrack = best
                updateLegacyArtwork()
                recompute()
            } else if failure == nil {
                clearLegacy()
            }
            if refreshQueued {
                refreshQueued = false
                refresh()
            }
        }
    }

    private func applyLegacy(info: [AnyHashable: Any], from source: MediaSource) {
        let state = info["Player State"] as? String ?? ""
        guard state == "Playing" || state == "Paused" else {
            if case .appleScript(source)? = legacyTrack?.origin { clearLegacy() }
            return
        }

        let milliseconds = (info["Total Time"] as? NSNumber)?.doubleValue ?? (info["Duration"] as? NSNumber)?.doubleValue
        var track = NowPlaying(
            player: PlayerApp.resolve(source.bundleID),
            origin: .appleScript(source),
            title: info["Name"] as? String ?? "",
            artist: info["Artist"] as? String ?? "",
            album: info["Album"] as? String ?? "",
            isPlaying: state == "Playing",
            duration: milliseconds.map { $0 / 1000 },
            position: (info["Playback Position"] as? NSNumber)?.doubleValue,
            sampledAt: Date()
        )

        if let old = legacyTrack, old.origin != track.origin, old.isPlaying, !track.isPlaying {
            return
        }
        if let old = legacyTrack, old.trackKey == track.trackKey {
            track.artworkURL = old.artworkURL
            if track.position == nil { track.position = old.position(at: Date()) }
        }

        progressGuard.reconcile(&track, now: Date())
        legacyTrack = track
        updateLegacyArtwork()
        recompute()
        if legacyAllowed, track.position == nil || (source == .spotify && track.artworkURL == nil) {
            refresh()
        }
    }

    private func playerTerminated(bundleID: String?) {
        guard let bundleID, legacyTrack?.player.bundleID == bundleID else { return }
        clearLegacy()
        refresh()
    }

    private func clearLegacy() {
        legacyTrack = nil
        legacyArtwork = nil
        legacyArtworkKey = nil
        legacyArtworkIsPlaceholder = true
        recompute()
    }

    private func runningLegacySources() -> [MediaSource] {
        let running = Set(NSWorkspace.shared.runningApplications.compactMap(\.bundleIdentifier))
        return MediaSource.allCases.filter { running.contains($0.bundleID) }
    }

    private func updateLegacyArtwork() {
        guard let track = legacyTrack else {
            legacyArtwork = nil
            legacyArtworkKey = nil
            return
        }
        let key = track.trackKey
        if legacyArtworkKey == key, !legacyArtworkIsPlaceholder || track.artworkURL == nil { return }
        if legacyArtworkKey != key {
            legacyArtworkKey = key
            legacyArtworkIsPlaceholder = true
            legacyArtwork = AppNames.icon(for: track.player.bundleID)
        }
        guard let url = track.artworkURL else { return }
        Task {
            guard let response = try? await URLSession.shared.data(from: url),
                  let image = NSImage(data: response.0),
                  legacyArtworkKey == key else { return }
            legacyArtwork = image
            legacyArtworkIsPlaceholder = false
            recompute()
        }
    }

    private static func queryScript(for source: MediaSource) -> String {
        switch source {
        case .appleMusic:
            return """
            tell application "Music"
                set s to player state as string
                if s is "stopped" then return "stopped"
                set t to current track
                return s & linefeed & (name of t) & linefeed & (artist of t) & linefeed & (album of t) & linefeed & ((duration of t) as string) & linefeed & ((player position) as string) & linefeed & ""
            end tell
            """
        case .spotify:
            return """
            tell application "Spotify"
                set s to player state as string
                if s is "stopped" then return "stopped"
                set t to current track
                return s & linefeed & (name of t) & linefeed & (artist of t) & linefeed & (album of t) & linefeed & (((duration of t) / 1000) as string) & linefeed & ((player position) as string) & linefeed & (artwork url of t)
            end tell
            """
        }
    }

    private static func parse(_ output: String, source: MediaSource) -> NowPlaying? {
        let lines = output.components(separatedBy: "\n")
        guard lines.count >= 6, lines[0] != "stopped" else { return nil }
        func number(_ text: String) -> Double? {
            Double(text.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: "."))
        }
        let artwork = lines.count > 6 ? lines[6].trimmingCharacters(in: .whitespaces) : ""
        return NowPlaying(
            player: PlayerApp.resolve(source.bundleID),
            origin: .appleScript(source),
            title: lines[1],
            artist: lines[2],
            album: lines[3],
            isPlaying: lines[0] == "playing",
            duration: number(lines[4]),
            position: number(lines[5]),
            sampledAt: Date(),
            artworkURL: artwork.isEmpty ? nil : URL(string: artwork)
        )
    }

    private static func friendly(_ failure: AppleScriptRunner.Failure, source: MediaSource) -> String {
        let name = AppNames.name(for: source.bundleID)
        if failure.message.contains("-1743") || failure.message.localizedCaseInsensitiveContains("not authorized") {
            return "请在「系统设置 → 隐私与安全性 → 自动化」里允许岛仔控制「\(name)」"
        }
        return "读取「\(name)」失败：\(failure.message)"
    }
}

struct MusicAppItem: Identifiable, Equatable {
    let bundleID: String
    let name: String
    let url: URL
    var id: String { bundleID }
}

/// 应用显示名与图标（按系统语言，例如「网易云音乐」）。
@MainActor
enum AppNames {
    private static var names: [String: String] = [:]
    private static var icons: [String: NSImage] = [:]

    private static let known: [String: String] = [
        "com.apple.Music": "音乐",
        "com.spotify.client": "Spotify",
        "com.netease.163music": "网易云音乐",
        "com.tencent.QQMusicMac": "QQ音乐",
        "com.luna.music": "汽水音乐",
        "com.bytedance.music": "汽水音乐",
        "com.kugou.mac.kugou": "酷狗音乐",
        "cn.kuwo.KuwoMusic": "酷我音乐",
        "com.qier222.yesplaymusic": "YesPlayMusic",
        "cn.toside.music.desktop": "落雪音乐",
        "com.listen1.listen1": "Listen 1",
        "com.apple.Safari": "Safari",
        "com.google.Chrome": "Chrome",
    ]

    static func name(for bundleID: String) -> String {
        if let cached = names[bundleID] { return cached }
        var name = known[bundleID] ?? bundleID
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) {
            let display = FileManager.default.displayName(atPath: url.path)
            name = display.hasSuffix(".app") ? String(display.dropLast(4)) : display
        }
        names[bundleID] = name
        return name
    }

    static func icon(for bundleID: String) -> NSImage? {
        if let cached = icons[bundleID] { return cached }
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else { return nil }
        let icon = NSWorkspace.shared.icon(forFile: url.path)
        icons[bundleID] = icon
        return icon
    }
}

/// 在后台线程运行 osascript，带超时，不阻塞界面。
enum AppleScriptRunner {
    struct Failure: Error {
        let message: String
    }

    static func run(_ source: String, timeout: TimeInterval = 4) async -> Result<String, Failure> {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                continuation.resume(returning: runSync(source, timeout: timeout))
            }
        }
    }

    private static func runSync(_ source: String, timeout: TimeInterval) -> Result<String, Failure> {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        process.arguments = ["-e", source]
        let output = Pipe()
        let errors = Pipe()
        process.standardOutput = output
        process.standardError = errors

        let finished = DispatchSemaphore(value: 0)
        process.terminationHandler = { _ in finished.signal() }
        do {
            try process.run()
        } catch {
            return .failure(Failure(message: error.localizedDescription))
        }
        if finished.wait(timeout: .now() + timeout) == .timedOut {
            process.terminate()
            return .failure(Failure(message: "AppleScript 超时"))
        }

        let out = String(data: output.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
        let err = String(data: errors.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
        if process.terminationStatus == 0 {
            return .success(out.trimmingCharacters(in: .newlines))
        }
        return .failure(Failure(message: err.trimmingCharacters(in: .whitespacesAndNewlines)))
    }
}

/// 从专辑封面缩略图采样提取一条柔和的主色调，用于界面氛围微光。
/// 在网易云按歌名、歌手找封面。只认同一首歌（歌手、时长都要对上，Live 版、翻唱不算），宁缺毋错。
enum CoverSearch {
    private static let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 5
        configuration.timeoutIntervalForResource = 10
        return URLSession(configuration: configuration)
    }()

    static func find(title: String, artist: String, duration: Double) async -> NSImage? {
        let query = "\(title) \(artist)".trimmingCharacters(in: .whitespaces)
        guard let url = URL(string: "https://music.163.com/api/cloudsearch/pc?s=\(SongMatch.urlEncode(query))&type=1&limit=10&offset=0") else { return nil }
        var request = URLRequest(url: url)
        request.setValue("Daozai/\(AppVersion.short) (macOS)", forHTTPHeaderField: "User-Agent")
        request.setValue("https://music.163.com", forHTTPHeaderField: "Referer")
        guard let (data, _) = try? await session.data(for: request), data.count <= 512 * 1024,
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              (root["code"] as? NSNumber)?.intValue == 200,
              let songs = (root["result"] as? [String: Any])?["songs"] as? [[String: Any]],
              let picture = pick(songs, title: title, artist: artist, duration: duration),
              var components = URLComponents(string: picture) else { return nil }
        // 只接受网易云的图片域名，按 256 缩略图下载。
        guard components.scheme == "https" || components.scheme == "http",
              let host = components.host, host.hasSuffix(".music.126.net") else { return nil }
        components.scheme = "https"
        components.query = "param=256y256"
        guard let imageURL = components.url,
              let (imageData, _) = try? await session.data(from: imageURL), imageData.count <= 2 * 1024 * 1024 else { return nil }
        return NSImage(data: imageData)
    }

    /// 搜索结果里挑同一首歌的封面地址，匹配规则和找歌词一样。
    static func pick(_ songs: [[String: Any]], title: String, artist: String, duration: Double) -> String? {
        var pictures: [String: String] = [:]
        let candidates = songs.enumerated().compactMap { index, song -> SongMatch.Candidate? in
            let album = (song["al"] ?? song["album"]) as? [String: Any]
            guard let picture = album?["picUrl"] as? String, !picture.isEmpty else { return nil }
            let artists = ((song["ar"] ?? song["artists"]) as? [[String: Any]] ?? []).compactMap { $0["name"] as? String }
            guard !artists.isEmpty else { return nil }
            let millis = ((song["dt"] ?? song["duration"]) as? NSNumber)?.doubleValue ?? 0
            let id = "\(index)"
            pictures[id] = picture
            return SongMatch.Candidate(id: id, name: song["name"] as? String ?? "", artists: artists.joined(separator: "、"), durationMillis: millis)
        }
        guard let best = SongMatch.candidates(candidates, track: title, artist: artist, duration: duration).first else { return nil }
        return pictures[best]
    }
}

enum ArtworkPalette {
    static func dominantColor(from image: NSImage) -> Color? {
        let size = 8
        guard let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: size,
            pixelsHigh: size,
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: size * 4,
            bitsPerPixel: 32
        ) else { return nil }

        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        image.draw(in: CGRect(x: 0, y: 0, width: size, height: size), from: .zero, operation: .copy, fraction: 1)
        NSGraphicsContext.restoreGraphicsState()

        guard let data = rep.bitmapData else { return nil }
        var bestScore = 0.0
        var bestRGB: (Double, Double, Double)?

        for i in 0..<(size * size) {
            let offset = i * 4
            let a = Double(data[offset + 3]) / 255.0
            guard a > 0.5 else { continue }
            let r = Double(data[offset]) / 255.0
            let g = Double(data[offset + 1]) / 255.0
            let b = Double(data[offset + 2]) / 255.0
            let maxC = max(r, g, b)
            let minC = min(r, g, b)
            let delta = maxC - minC
            let brightness = maxC
            // 忽略过暗和近乎纯白灰的像素，优先选择鲜艳且亮度适中的颜色。
            guard brightness > 0.22, brightness < 0.95, delta > 0.14 else { continue }
            let saturation = maxC > 0 ? delta / maxC : 0
            let score = saturation * 1.6 + (1.0 - abs(brightness - 0.6))
            if score > bestScore {
                bestScore = score
                bestRGB = (r, g, b)
            }
        }
        guard let rgb = bestRGB else { return nil }
        return Color(red: rgb.0, green: rgb.1, blue: rgb.2)
    }
}
