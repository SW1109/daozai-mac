import Foundation

/// 歌名、歌手的规范化与候选匹配。逐函数移植自岛仔 src/lyrics.rs，规则保持一致：
/// 歌名规范化后必须相同，歌手集合必须相同（第二轮允许「播放器只报主艺人」），
/// 时长差不超过 max(3%, 10 秒)，避免套错翻唱、Live 或其他版本。
enum SongMatch {
    struct Identity: Equatable {
        var title: String
        var artists: [String]
    }

    struct Candidate {
        var id: String
        var name: String
        var artists: String
        /// 毫秒
        var durationMillis: Double
    }

    private static func regex(_ pattern: String, _ options: NSRegularExpression.Options = []) -> NSRegularExpression {
        try! NSRegularExpression(pattern: pattern, options: options)
    }

    private static let feature = regex(#"\b(?:feat(?:uring)?|ft)(?:\.\s*|\s+)([^()（）\[\]]+)[)）\]]?\s*$"#, [.caseInsensitive])
    private static let suffix = regex(#"\s*[\(\[（【]\s*(?:official(?:\s+music)?\s+(?:video|audio)|lyrics?|lyric\s+video)\s*[\)\]）】]"#, [.caseInsensitive])
    private static let leadingTag = regex(#"^\s*(?:【[^】]*】|\[[^\]]*\])\s*"#)
    private static let trailingTag = regex(#"\s*(?:\([^()]*\)|（[^（）]*）|\[[^\]]*\]|【[^】]*】)\s*$"#)

    private static func replace(_ pattern: NSRegularExpression, in text: String, with template: String = "") -> String {
        pattern.stringByReplacingMatches(in: text, range: NSRange(text.startIndex..., in: text), withTemplate: template)
    }

    /// 小写、只留字母和数字（含中日韩文字）。
    static func normalized(_ text: String) -> String {
        String(text.lowercased().filter { $0.isLetter || $0.isNumber })
    }

    static func artistSet(_ artist: String) -> [String] {
        let separators: Set<Character> = ["/", "、", ",", "，", "&", ";", "；"]
        let parts = artist.split(whereSeparator: { separators.contains($0) })
            .map { normalized(String($0)) }
            .filter { !$0.isEmpty }
        return Array(Set(parts)).sorted()
    }

    /// 把「feat. 某某」拆出来：(主体, 合唱者)。
    static func splitFeature(_ text: String) -> (String, String) {
        let range = NSRange(text.startIndex..., in: text)
        guard let match = feature.firstMatch(in: text, range: range),
              let whole = Range(match.range, in: text),
              let guestRange = Range(match.range(at: 1), in: text) else {
            return (text.trimmingCharacters(in: .whitespaces), "")
        }
        var head = String(text[..<whole.lowerBound])
        while let last = head.last, [" ", "(", "（", "["].contains(last) { head.removeLast() }
        return (head, text[guestRange].trimmingCharacters(in: .whitespaces))
    }

    static func cleanTitle(_ track: String) -> String {
        replace(suffix, in: track).split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    /// 合唱署名可能位于歌名或歌手字段；只移动明确的署名，保留 Live、Remix 等版本信息。
    static func identity(title: String, artist: String) -> Identity {
        let (body, guests) = splitFeature(cleanTitle(title))
        let (lead, featured) = splitFeature(artist)
        let artists = artist.trimmingCharacters(in: .whitespaces).isEmpty ? [] : artistSet("\(lead)/\(featured)/\(guests)")
        return Identity(title: normalized(body), artists: artists)
    }

    static func searchTerms(track: String, artist: String) -> (String, String) {
        (splitFeature(cleanTitle(track)).0, splitFeature(artist).0)
    }

    static func creditMatch(played: Identity, track: String, candidate: Identity, leadOnly: Bool) -> Bool {
        guard !played.artists.isEmpty, played.title == candidate.title else { return false }
        if !leadOnly { return played.artists == candidate.artists }
        return played.artists.count == 1
            && splitFeature(cleanTitle(track)).1.isEmpty
            && candidate.artists.contains(played.artists[0])
    }

    /// 对应上游 netease_candidates：返回最多 3 个候选 ID，歌名完全一致、时长更接近的在前。
    static func candidates(_ items: [Candidate], track: String, artist: String, duration: Double) -> [String] {
        let title = normalized(track)
        let played = identity(title: track, artist: artist)
        var matches: [(order: Int, id: String, inexact: Bool, difference: Double)] = []
        for leadOnly in [false, true] where matches.isEmpty {
            for (order, item) in items.enumerated() {
                guard creditMatch(played: played, track: track, candidate: identity(title: item.name, artist: item.artists), leadOnly: leadOnly) else { continue }
                let candidateDuration = item.durationMillis / 1000
                let difference = duration > 0 ? abs(candidateDuration - duration) : 0
                if duration > 0 && difference > max(duration * 0.03, 10) { continue }
                matches.append((order, item.id, normalized(item.name) != title, difference))
            }
        }
        return matches
            .sorted { a, b in
                if a.inexact != b.inexact { return !a.inexact }
                if a.difference != b.difference { return a.difference < b.difference }
                return a.order < b.order
            }
            .prefix(3)
            .map { $0.id }
    }

    /// 电台、网页播放器把「歌名 - 歌手」整个放进标题、歌手栏留空：拆成两半，只拆唯一的一个分隔符。
    static func splitTitleArtist(_ title: String) -> (String, String)? {
        for separator in [" - ", " – ", " — "] {
            let pieces = title.components(separatedBy: separator)
            guard pieces.count == 2 else { continue }
            let left = pieces[0].trimmingCharacters(in: .whitespaces)
            let right = pieces[1].trimmingCharacters(in: .whitespaces)
            if !left.isEmpty && !right.isEmpty { return (left, right) }
        }
        return nil
    }

    /// 去掉开头的节目标注（【电台】、[DJ]）和结尾的版本标注（(DJ版)、（伴奏）），只留歌名本体。
    static func bareTitle(_ title: String) -> String {
        var text = title.trimmingCharacters(in: .whitespaces)
        while true {
            let next = replace(trailingTag, in: replace(leadingTag, in: text)).trimmingCharacters(in: .whitespaces)
            if next == text || next.isEmpty { return text }
            text = next
        }
    }

    /// 与上游 urlencode 相同：只保留 RFC 3986 非保留字符。
    static func urlEncode(_ text: String) -> String {
        var out = ""
        for byte in text.utf8 {
            switch byte {
            case UInt8(ascii: "A")...UInt8(ascii: "Z"), UInt8(ascii: "a")...UInt8(ascii: "z"),
                 UInt8(ascii: "0")...UInt8(ascii: "9"), UInt8(ascii: "-"), UInt8(ascii: "_"),
                 UInt8(ascii: "."), UInt8(ascii: "~"):
                out.append(Character(Unicode.Scalar(byte)))
            default:
                out += String(format: "%%%02X", byte)
            }
        }
        return out
    }
}
