import Foundation

/// 在线查词与本地缓存。查找顺序、兜底策略、缓存规则逐项移植自岛仔 src/lyrics.rs：
///
/// - 来源顺序：网易云 → QQ 音乐 → LRCLIB，任一来源给出同步歌词就停止；
/// - 罗马音版本只作备选，继续找原文；都没有同步歌词时退回纯文本；
/// - 落空后的兜底：歌手为空时从标题拆出「歌名 - 歌手」；去掉节目 / 版本标注后再查（有时长时才做）；
/// - 同步歌词写入缓存；所有来源都正常回应却没有歌词，记住 7 天不再联网；网络失败不记。
struct LyricsFetcher: Sendable {
    enum Source: Int, CaseIterable, Sendable {
        case netease, qq, lrclib
    }

    var netease: String? = "https://music.163.com"
    var qq: String? = "https://c.y.qq.com"
    var lrclib: String? = "https://lrclib.net"
    var cacheDirectory: URL? = LyricsFetcher.defaultCacheDirectory
    /// 手动「重试」时跳过「近期已确认没有歌词」的记录。
    var skipNegativeCache = false

    static let negativeTTL: TimeInterval = 7 * 24 * 3600

    static var defaultCacheDirectory: URL? {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first?
            .appendingPathComponent("io.github.daozai.mac/lyrics", isDirectory: true)
    }

    /// 对应上游 fetch_online_detail。
    func fetch(track rawTrack: String, artist rawArtist: String, duration: Double) async -> Result<Lyrics, LyricsError> {
        let track = rawTrack.trimmingCharacters(in: .whitespaces)
        let artist = rawArtist.trimmingCharacters(in: .whitespaces)
        guard !track.isEmpty else { return .failure(.incompleteMetadata) }
        // 上游这里要求歌手非空；macOS 上浏览器常把「歌名 - 歌手」整个放进标题，所以能拆开时也继续。
        if artist.isEmpty && SongMatch.splitTitleArtist(track) == nil {
            return .failure(.incompleteMetadata)
        }

        let path = cachePath(track: track, artist: artist, duration: duration)
        if let path, let cached = readCache(path), !LyricsText.romanized(track: track, lyrics: cached) {
            return .success(cached)
        }
        if let path, let remembered = readNegative(path) {
            return remembered
        }

        let (result, failed) = await fetchWithFallbacks(track: track, artist: artist, duration: duration)
        if let path {
            switch result {
            case .success(let lyrics) where lyrics.synced:
                // 罗马音版本照常显示，但不缓存，下次仍尝试找原文。
                if !LyricsText.romanized(track: track, lyrics: lyrics) { writeCache(path, lyrics) }
            case .success(let lyrics) where !failed:
                writeNegative(path, plain: lyrics)
            case .failure(.notFound) where !failed:
                writeNegative(path, plain: nil)
            default:
                break
            }
        }
        return result
    }

    // MARK: - 兜底（对应上游 fetch_with_sources_detail）

    private func fetchWithFallbacks(track: String, artist: String, duration: Double) async -> (Result<Lyrics, LyricsError>, Bool) {
        var attempts: [(title: String, artist: String)] = []
        if !artist.isEmpty {
            attempts.append((track, artist))
        } else if let pair = SongMatch.splitTitleArtist(track) {
            attempts.append((pair.0, pair.1))
            attempts.append((pair.1, pair.0))
        }
        let bare = SongMatch.bareTitle(track)
        if duration > 0, bare != track, !artist.isEmpty {
            attempts.append((bare, artist))
        }

        var best: Result<Lyrics, LyricsError>?
        for attempt in attempts {
            let (result, failed) = await fetchOnce(track: attempt.title, artist: attempt.artist, duration: duration)
            // 有来源断网或限流时不再追加尝试，免得一首歌放大成多倍请求。
            if failed { return (result, true) }
            if case .success(let lyrics) = result, lyrics.synced { return (result, false) }
            switch (best, result) {
            case (nil, _): best = result
            case (.failure?, .success): best = result
            default: break
            }
        }
        return (best ?? .failure(.notFound), false)
    }

    /// 对应上游 fetch_with_sources_once。第二个返回值表示是否有来源失败（断网、限流、响应异常）。
    private func fetchOnce(track: String, artist: String, duration: Double) async -> (Result<Lyrics, LyricsError>, Bool) {
        var plain: Lyrics?
        var transliterated: Lyrics?
        var failure: LyricsError?

        for source in Source.allCases {
            let result: Result<Lyrics, LyricsError>
            switch source {
            case .netease:
                guard let base = netease else { continue }
                result = await fetchNetease(base: base, track: track, artist: artist, duration: duration)
            case .qq:
                guard let base = qq else { continue }
                result = await fetchQQ(base: base, track: track, artist: artist, duration: duration)
            case .lrclib:
                guard let base = lrclib else { continue }
                result = await fetchLRCLIB(base: base, track: track, artist: artist, duration: duration)
            }

            switch result {
            case .success(let lyrics) where lyrics.synced && LyricsText.romanized(track: track, lyrics: lyrics):
                if transliterated == nil { transliterated = lyrics }
            case .success(let lyrics) where lyrics.synced:
                return (.success(lyrics), failure != nil)
            case .success(let lyrics):
                if plain == nil { plain = lyrics }
            case .failure(.notFound):
                break
            case .failure(let error):
                if failure == nil { failure = error }
            }
        }

        let failed = failure != nil
        // 没有原文同步歌词时，罗马音同步歌词仍比纯文本更有用（岛上能逐句显示）。
        if let transliterated { return (.success(transliterated), failed) }
        if let plain { return (.success(plain), failed) }
        if let failure { return (.failure(failure), true) }
        return (.failure(.notFound), false)
    }

    // MARK: - 网易云

    private func fetchNetease(base: String, track: String, artist: String, duration: Double) async -> Result<Lyrics, LyricsError> {
        let (queryTitle, queryArtist) = SongMatch.searchTerms(track: track, artist: artist)
        var candidates: [String] = []
        // 「歌名 歌手」搜不到时再只按歌名搜一次：多歌手、译名歌手常让组合关键词落空，匹配仍校验歌手和时长。
        let queries = ["\(queryTitle) \(queryArtist)", queryTitle]
        search: for (index, query) in queries.enumerated() {
            let url = "\(base)/api/search/get/web?s=\(SongMatch.urlEncode(query))&type=1&limit=30"
            let root: [String: Any]
            switch await HTTP.json(url, referer: base) {
            case .success(let value):
                root = value as? [String: Any] ?? [:]
            case .failure(let error):
                if index == 0 { return .failure(error) }
                break search
            }
            guard (root["code"] as? NSNumber)?.intValue == 200 else {
                if index == 0 { return .failure(.unavailable("网易云搜索未成功")) }
                break
            }
            let songs = (root["result"] as? [String: Any])?["songs"] as? [[String: Any]] ?? []
            let items = songs.compactMap { song -> SongMatch.Candidate? in
                guard let id = (song["id"] as? NSNumber)?.int64Value else { return nil }
                let artists = (song["artists"] ?? song["ar"]) as? [[String: Any]] ?? []
                guard !artists.isEmpty else { return nil }
                let names = artists.compactMap { $0["name"] as? String }.joined(separator: "、")
                let millis = ((song["duration"] ?? song["dt"]) as? NSNumber)?.doubleValue ?? 0
                return SongMatch.Candidate(id: String(id), name: song["name"] as? String ?? "", artists: names, durationMillis: millis)
            }
            candidates = SongMatch.candidates(items, track: track, artist: artist, duration: duration)
            if !candidates.isEmpty { break }
        }
        return await neteaseLyrics(base: base, ids: candidates)
    }

    private func neteaseLyrics(base: String, ids: [String]) async -> Result<Lyrics, LyricsError> {
        var plain: Lyrics?
        var failure = LyricsError.notFound
        for id in ids {
            switch await neteaseSong(base: base, id: id) {
            case .success(let lyrics) where lyrics.synced: return .success(lyrics)
            case .success(let lyrics): plain = lyrics
            case .failure(.notFound): break
            case .failure(let error): failure = error
            }
        }
        if let plain { return .success(plain) }
        return .failure(failure)
    }

    private func neteaseSong(base: String, id: String) async -> Result<Lyrics, LyricsError> {
        let root: [String: Any]
        switch await HTTP.json("\(base)/api/song/lyric?id=\(id)&lv=-1&kv=-1&tv=-1", referer: base) {
        case .success(let value): root = value as? [String: Any] ?? [:]
        case .failure(let error): return .failure(error)
        }
        guard (root["code"] as? NSNumber)?.intValue == 200 else { return .failure(.unavailable("网易云取词未成功")) }
        if root["nolyric"] as? Bool == true || root["uncollected"] as? Bool == true { return .failure(.notFound) }
        guard let raw = (root["lrc"] as? [String: Any])?["lyric"] as? String,
              !raw.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return .failure(.notFound) }
        return .success(LyricsText.fromText(raw))
    }

    // MARK: - QQ 音乐

    private func fetchQQ(base: String, track: String, artist: String, duration: Double) async -> Result<Lyrics, LyricsError> {
        guard !track.isEmpty, !artist.isEmpty else { return .failure(.incompleteMetadata) }
        let (queryTitle, queryArtist) = SongMatch.searchTerms(track: track, artist: artist)
        let query = SongMatch.urlEncode("\(queryTitle) \(queryArtist)")
        let referer = "https://y.qq.com/"
        let root: [String: Any]
        switch await HTTP.json("\(base)/soso/fcgi-bin/client_search_cp?w=\(query)&format=json&p=1&n=12", referer: referer, retry: true) {
        case .success(let value): root = value as? [String: Any] ?? [:]
        case .failure(let error): return .failure(error)
        }
        guard (root["code"] as? NSNumber)?.intValue == 0 else { return .failure(.unavailable("QQ 音乐搜索未成功")) }
        guard let list = ((root["data"] as? [String: Any])?["song"] as? [String: Any])?["list"] as? [[String: Any]] else {
            return .failure(.invalidResponse("QQ 音乐未返回歌曲列表"))
        }

        // 统一字段后复用严格匹配，保留歌手、版本与时长约束。
        let items = list.enumerated().map { pair -> SongMatch.Candidate in
            let (index, item) = (pair.offset, pair.element)
            let singers = (item["singer"] as? [[String: Any]] ?? []).compactMap { $0["name"] as? String }.joined(separator: "、")
            let seconds = (item["interval"] as? NSNumber)?.doubleValue ?? 0
            return SongMatch.Candidate(id: String(index), name: item["songname"] as? String ?? "", artists: singers, durationMillis: seconds * 1000)
        }
        let mids = SongMatch.candidates(items, track: track, artist: artist, duration: duration).compactMap { index -> String? in
            guard let i = Int(index), list.indices.contains(i),
                  let mid = list[i]["songmid"] as? String, !mid.isEmpty,
                  mid.unicodeScalars.allSatisfy({ $0.isASCII && CharacterSet.alphanumerics.contains($0) }) else { return nil }
            return mid
        }

        var plain: Lyrics?
        var failure = LyricsError.notFound
        for mid in mids {
            let lyricRoot: [String: Any]
            switch await HTTP.json("\(base)/lyric/fcgi-bin/fcg_query_lyric_new.fcg?songmid=\(mid)&format=json&nobase64=1", referer: referer, retry: true) {
            case .success(let value): lyricRoot = value as? [String: Any] ?? [:]
            case .failure(let error):
                failure = error
                continue
            }
            guard (lyricRoot["code"] as? NSNumber)?.intValue == 0 else {
                failure = .unavailable("QQ 音乐取词未成功")
                continue
            }
            if let raw = lyricRoot["lyric"] as? String, !raw.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                let lyrics = LyricsText.fromText(HTTP.decodeEntities(raw))
                if lyrics.synced { return .success(lyrics) }
                if plain == nil { plain = lyrics }
            }
        }
        if let plain { return .success(plain) }
        return .failure(failure)
    }

    // MARK: - LRCLIB

    private func fetchLRCLIB(base: String, track: String, artist: String, duration: Double) async -> Result<Lyrics, LyricsError> {
        let played = SongMatch.identity(title: track, artist: artist)
        let (queryTitle, queryArtist) = SongMatch.searchTerms(track: track, artist: artist)
        let url = "\(base)/api/search?track_name=\(SongMatch.urlEncode(queryTitle))&artist_name=\(SongMatch.urlEncode(queryArtist))"
        let items: [[String: Any]]
        switch await HTTP.json(url, referer: base) {
        case .success(let value):
            guard let array = value as? [[String: Any]] else { return .failure(.invalidResponse("预期歌词列表")) }
            items = array
        case .failure(let error):
            return .failure(error)
        }

        // 先要求歌手完全相同，没有时再允许「播放器只报主艺人」的合唱署名。
        func pick(_ leadOnly: Bool) -> [[String: Any]] {
            items.filter { item in
                let candidate = SongMatch.identity(title: item["trackName"] as? String ?? "", artist: item["artistName"] as? String ?? "")
                return SongMatch.creditMatch(played: played, track: track, candidate: candidate, leadOnly: leadOnly)
            }
        }
        let strict = pick(false)
        let matches = strict.isEmpty ? pick(true) : strict

        // 同一首韩文、日文歌常同时有原文和罗马音版本：原文优先，其次时长更接近。
        var synced: (lyrics: Lyrics, roman: Bool, score: Double)?
        var plain: (lyrics: Lyrics, score: Double)?
        for item in matches {
            let length = (item["duration"] as? NSNumber)?.doubleValue ?? 0
            let score = duration > 0 ? abs(length - duration) : 0
            if duration > 0, length > 0, score > max(duration * 0.03, 10) { continue }
            if let raw = item["syncedLyrics"] as? String {
                let parsed = LyricsText.parseLRC(raw)
                let roman = LyricsText.romanized(track: track, lyrics: parsed)
                if !parsed.isEmpty {
                    if let kept = synced {
                        if (!roman && kept.roman) || (roman == kept.roman && score < kept.score) {
                            synced = (parsed, roman, score)
                        }
                    } else {
                        synced = (parsed, roman, score)
                    }
                }
            }
            if let raw = item["plainLyrics"] as? String, !raw.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
               plain == nil || score < plain!.score {
                plain = (LyricsText.fromPlain(raw), score)
            }
        }
        if let synced { return .success(synced.lyrics) }
        if let plain { return .success(plain.lyrics) }
        return .failure(.notFound)
    }

    // MARK: - 缓存

    /// 与上游 cache_path 相同的键：FNV-1a 64 位哈希（规范化歌名|歌手|时长取整）。
    func cachePath(track: String, artist: String, duration: Double) -> URL? {
        guard let cacheDirectory else { return nil }
        let key = "\(SongMatch.normalized(track))|\(SongMatch.normalized(artist))|\(String(format: "%.0f", duration))"
        var hash: UInt64 = 14695981039346656037
        for byte in key.utf8 {
            hash = (hash ^ UInt64(byte)) &* 1099511628211
        }
        return cacheDirectory.appendingPathComponent(String(format: "%016llx.lrc", hash))
    }

    private func negativePath(_ path: URL) -> URL {
        path.deletingPathExtension().appendingPathExtension("none")
    }

    private func readCache(_ path: URL) -> Lyrics? {
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: path.path),
              ((attributes[.size] as? NSNumber)?.intValue ?? 0) <= LyricsText.maxText,
              let raw = try? String(contentsOf: path, encoding: .utf8) else { return nil }
        let lyrics = LyricsText.parseLRC(raw)
        return lyrics.synced && lyrics.lines.contains(where: { !$0.text.isEmpty }) ? lyrics : nil
    }

    private func writeCache(_ path: URL, _ lyrics: Lyrics) {
        try? FileManager.default.createDirectory(at: path.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? LyricsText.serialize(lyrics).write(to: path, atomically: true, encoding: .utf8)
    }

    private func readNegative(_ path: URL) -> Result<Lyrics, LyricsError>? {
        guard !skipNegativeCache else { return nil }
        let file = negativePath(path)
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: file.path),
              let modified = attributes[.modificationDate] as? Date,
              Date().timeIntervalSince(modified) < Self.negativeTTL,
              ((attributes[.size] as? NSNumber)?.intValue ?? 0) <= LyricsText.maxText,
              let raw = try? String(contentsOf: file, encoding: .utf8) else { return nil }
        let lyrics = LyricsText.fromPlain(raw)
        return lyrics.isEmpty ? .failure(.notFound) : .success(lyrics)
    }

    private func writeNegative(_ path: URL, plain: Lyrics?) {
        let file = negativePath(path)
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        let text = plain?.lines.map(\.text).joined(separator: "\n") ?? ""
        try? text.write(to: file, atomically: true, encoding: .utf8)
    }
}

/// 歌词请求：5 秒超时、限制响应大小；QQ 的偶发超时、网关错误重试一次。
enum HTTP {
    private static let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 5
        configuration.timeoutIntervalForResource = 10
        configuration.httpCookieStorage = nil
        return URLSession(configuration: configuration)
    }()

    static func json(_ url: String, referer: String, retry: Bool = false) async -> Result<Any, LyricsError> {
        let first = await request(url, referer: referer)
        if retry, case .failure(.unavailable(let reason)) = first, reason.hasPrefix("retryable") {
            try? await Task.sleep(nanoseconds: 200_000_000)
            return await request(url, referer: referer)
        }
        return first
    }

    private static func request(_ url: String, referer: String) async -> Result<Any, LyricsError> {
        guard let address = URL(string: url) else { return .failure(.invalidResponse("地址无效")) }
        var request = URLRequest(url: address)
        request.setValue("Daozai/\(AppVersion.short) (macOS)", forHTTPHeaderField: "User-Agent")
        request.setValue(referer, forHTTPHeaderField: "Referer")
        request.setValue("application/json", forHTTPHeaderField: "Accept")

        let received: (Data, URLResponse)
        do {
            received = try await session.data(for: request)
        } catch {
            return .failure(.unavailable("retryable: \(error.localizedDescription)"))
        }
        let (data, response) = received
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            let retryable = [408, 500, 502, 503, 504].contains(http.statusCode)
            return .failure(.unavailable("\(retryable ? "retryable: " : "")HTTP \(http.statusCode)"))
        }
        guard data.count <= 2 * LyricsText.maxText else { return .failure(.invalidResponse("歌词响应超过大小上限")) }
        guard let object = try? JSONSerialization.jsonObject(with: Self.stripCallback(data), options: [.fragmentsAllowed]) else {
            return .failure(.invalidResponse("不是有效的 JSON"))
        }
        return .success(object)
    }

    /// 个别接口会返回 JSONP（callback({...})），去掉外壳。
    private static func stripCallback(_ data: Data) -> Data {
        guard let first = data.first(where: { !($0 == 0x20 || $0 == 0x0A || $0 == 0x0D || $0 == 0x09) }),
              first != UInt8(ascii: "{"), first != UInt8(ascii: "["),
              let open = data.firstIndex(of: UInt8(ascii: "(")),
              let close = data.lastIndex(of: UInt8(ascii: ")")), open < close else { return data }
        return data.subdata(in: data.index(after: open)..<close)
    }

    /// QQ 音乐的歌词可能带 HTML 数字实体（&#58; 之类），解析前还原。
    static func decodeEntities(_ text: String) -> String {
        guard text.contains("&") else { return text }
        var out = ""
        var rest = Substring(text)
        while let amp = rest.firstIndex(of: "&") {
            out += rest[..<amp]
            let tail = rest[amp...]
            guard let semi = tail.prefix(10).firstIndex(of: ";") else {
                out += "&"
                rest = tail.dropFirst()
                continue
            }
            let entity = tail[tail.index(after: tail.startIndex)..<semi]
            var decoded: String?
            switch entity {
            case "amp": decoded = "&"
            case "lt": decoded = "<"
            case "gt": decoded = ">"
            case "quot": decoded = "\""
            case "apos": decoded = "'"
            case "nbsp": decoded = " "
            default:
                if entity.hasPrefix("#x") || entity.hasPrefix("#X") {
                    decoded = UInt32(entity.dropFirst(2), radix: 16).flatMap { Unicode.Scalar($0) }.map { String(Character($0)) }
                } else if entity.hasPrefix("#") {
                    decoded = UInt32(entity.dropFirst(), radix: 10).flatMap { Unicode.Scalar($0) }.map { String(Character($0)) }
                }
            }
            if let decoded {
                out += decoded
                rest = tail[tail.index(after: semi)...]
            } else {
                out += "&"
                rest = tail.dropFirst()
            }
        }
        out += rest
        return out
    }
}

enum AppVersion {
    static var short: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0.18.0"
    }
}
