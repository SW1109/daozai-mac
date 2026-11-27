import Foundation

// 歌词数据与解析。逐函数移植自岛仔 src/lyrics.rs（v0.6.70），行为保持一致；
// 等 Rust 核心接入网络层后，可以整体换回 Rust 实现。

struct LyricsLine: Equatable {
    /// 秒
    var t: Double
    var text: String
}

struct Lyrics: Equatable {
    var lines: [LyricsLine] = []
    var synced = false

    var isEmpty: Bool { lines.isEmpty }

    /// 当前时间点应显示的行号（对应上游 `index_at`）。
    func index(at seconds: Double) -> Int? {
        lines.lastIndex { $0.t <= seconds }
    }
}

enum LyricsError: Error, Equatable {
    case unavailable(String)
    case notFound
    case invalidResponse(String)
    case incompleteMetadata

    var label: String {
        switch self {
        case .unavailable: return "暂未获取歌词，请重试"
        case .notFound: return "未找到匹配歌词"
        case .invalidResponse: return "歌词响应异常"
        case .incompleteMetadata: return "播放器未提供完整歌曲信息"
        }
    }

    /// 网络类错误：结果可能不完整，不能记成「确认没有歌词」。
    var isFailure: Bool {
        switch self {
        case .notFound: return false
        default: return true
        }
    }
}

enum LyricsText {
    static let maxText = 1024 * 1024
    static let maxLines = 5000
    static let maxLineText = 8192

    /// mm:ss.xx 或 mm:ss:xx
    static func parseTime(_ tag: Substring) -> Double? {
        let parts = tag.split(separator: ":", omittingEmptySubsequences: false)
        guard parts.count == 2 || parts.count == 3,
              let minutes = UInt(parts[0].trimmingCharacters(in: .whitespaces)) else { return nil }
        let rest = parts[1].trimmingCharacters(in: .whitespaces)
        let secondsText = parts.count == 3 ? "\(rest).\(parts[2])" : rest.replacingOccurrences(of: ",", with: ".")
        guard let seconds = Double(secondsText), seconds.isFinite, seconds >= 0, seconds < 60 else { return nil }
        return Double(minutes) * 60 + seconds
    }

    static func parseLRC(_ raw: String) -> Lyrics {
        guard raw.utf8.count <= maxText else { return Lyrics() }
        var lines: [LyricsLine] = []
        var copied = 0
        for rawLine in raw.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline) {
            var times: [Double] = []
            var text = Substring(rawLine)
            while text.hasPrefix("[") {
                guard let end = text.firstIndex(of: "]") else { break }
                let tag = text[text.index(after: text.startIndex)..<end]
                if let t = parseTime(tag) {
                    times.append(t)
                } else if !times.isEmpty {
                    break
                }
                text = text[text.index(after: end)...]
            }
            let body = text.trimmingCharacters(in: .whitespaces)
            copied += body.utf8.count * times.count
            if body.utf8.count > maxLineText || copied > 2 * maxText || lines.count + times.count > maxLines {
                return Lyrics()
            }
            if body.isEmpty && times.isEmpty { continue }
            for t in times {
                lines.append(LyricsLine(t: t, text: body))
            }
        }
        // 稳定排序：同一时间的行保持原顺序。
        lines = lines.enumerated().sorted { a, b in
            a.element.t == b.element.t ? a.offset < b.offset : a.element.t < b.element.t
        }.map { $0.element }
        return Lyrics(lines: lines, synced: !lines.isEmpty)
    }

    /// 纯文本没有同步时间，保留正文但不伪造逐行时间戳。
    static func fromPlain(_ raw: String) -> Lyrics {
        guard raw.utf8.count <= maxText else { return Lyrics() }
        let rows = raw.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline)
        guard rows.count <= maxLines, !rows.contains(where: { $0.utf8.count > maxLineText }) else { return Lyrics() }
        let lines = rows
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
            .map { LyricsLine(t: 0, text: $0) }
        return Lyrics(lines: lines, synced: false)
    }

    private static let credit = try! NSRegularExpression(
        pattern: #"^\s*(?:作词|作曲|编曲|词|曲|演唱|原唱|制作人|监制|混音|母带|和声|吉他|贝斯|鼓|弦乐|录音|出品|发行|OP|SP|Lyrics?|Lyricist|Composer|Arranger|Producer)\s*[:：]"#
    )

    static func isCredit(_ text: String) -> Bool {
        credit.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) != nil
    }

    /// 网易云「暂无自动滚动」的歌常只有作词、作曲几行带时间，正文没有时间戳；这种不能当同步歌词。
    static func fromText(_ raw: String) -> Lyrics {
        let lyrics = parseLRC(raw)
        let bodyTimed = lyrics.lines.contains { !$0.text.trimmingCharacters(in: .whitespaces).isEmpty && !isCredit($0.text) }
        if lyrics.synced && bodyTimed { return lyrics }
        // 去掉行首时间标签与网易云的 JSON 署名行，保留可读正文。
        let text = raw.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline)
            .filter { !$0.drop(while: \.isWhitespace).hasPrefix("{\"t\"") }
            .map { line -> Substring in
                var rest = line.drop(while: \.isWhitespace)
                while rest.hasPrefix("["), let end = rest.firstIndex(of: "]"),
                      parseTime(rest[rest.index(after: rest.startIndex)..<end]) != nil {
                    rest = rest[rest.index(after: end)...]
                }
                return rest
            }
            .joined(separator: "\n")
        return fromPlain(text)
    }

    private static func isNativeScript(_ scalar: Unicode.Scalar) -> Bool {
        // 韩文音节与字母、日文假名：这类歌名对应的歌词正文应以同一种文字为主。
        switch scalar.value {
        case 0xAC00...0xD7A3, 0x1100...0x11FF, 0x3130...0x318F, 0x3040...0x30FF: return true
        default: return false
        }
    }

    /// 歌名是韩文或日文假名，歌词正文却几乎全是拉丁字母：判定为罗马音（音译）版本。
    static func romanized(track: String, lyrics: Lyrics) -> Bool {
        guard track.unicodeScalars.contains(where: isNativeScript) else { return false }
        var native = 0, latin = 0
        for line in lyrics.lines where !isCredit(line.text) {
            for scalar in line.text.unicodeScalars {
                if isNativeScript(scalar) {
                    native += 1
                } else if scalar.isASCII, CharacterSet.letters.contains(scalar) {
                    latin += 1
                }
            }
        }
        return latin >= 40 && native * 20 < native + latin
    }

    /// 缓存文件格式与上游 write_cache 相同：[mm:ss.sss]正文
    static func serialize(_ lyrics: Lyrics) -> String {
        lyrics.lines.map { line in
            let minutes = Int(line.t / 60)
            let seconds = line.t.truncatingRemainder(dividingBy: 60)
            return String(format: "[%02ld:%06.3f]%@\n", minutes, seconds, line.text)
        }.joined()
    }
}
