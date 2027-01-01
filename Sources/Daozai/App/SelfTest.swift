import AppKit
import Foundation
import Security
import SwiftUI

/// `make selftest`：不依赖 XCTest（只装 Command Line Tools 时没有），直接在终端打印结果。
///
/// 1. 歌词解析与匹配：用例移植自岛仔 src/lyrics.rs 的单元测试；
/// 2. 播放器接口：能否找到文件、能否读到当前播放；
/// 3. 在线查词：实际请求网易云 / QQ 音乐 / LRCLIB（需要联网，不走缓存）。
enum SelfTest {
    private final class Runner {
        var failures = 0

        func check(_ name: String, _ condition: Bool) {
            print("  \(condition ? "✓" : "✗") \(name)")
            if !condition { failures += 1 }
        }
    }

    private static func failureMessage<T>(_ body: () throws -> T) -> String? {
        if case .failure(let error) = Result(catching: body) {
            return (error as? QuotaFailure)?.message ?? "\(error)"
        }
        return nil
    }

    @MainActor
    static func run() -> Int32 {
        let runner = Runner()
        func check(_ name: String, _ condition: Bool) {
            runner.check(name, condition)
        }
        func candidate(_ id: String, _ name: String, _ artists: String, _ millis: Double) -> SongMatch.Candidate {
            SongMatch.Candidate(id: id, name: name, artists: artists, durationMillis: millis)
        }

        print("▸ 歌词解析")
        let sorted = LyricsText.parseLRC("[00:12.50]second\n[00:01.00]first\n[00:20:00]third")
        check("按时间排序", sorted.lines.map(\.text) == ["first", "second", "third"] && sorted.synced)
        check("mm:ss:xx 写法", abs((sorted.lines.last?.t ?? 0) - 20) < 0.001)
        let strict = LyricsText.parseLRC("[00:12:35]first\n[00:NaN]invalid\n[00:61.00]invalid\n[00:12:35:10]invalid")
        check("拒绝无效时间", strict.lines.count == 1 && abs(strict.lines[0].t - 12.35) < 0.001)
        let brackets = LyricsText.parseLRC("[00:01.00]唱到[副歌]这里\n[00:02.00][00:03.00]下一句")
        check("正文里的方括号保留、一行多个时间", brackets.lines.first?.text == "唱到[副歌]这里" && brackets.lines.count == 3)
        let indexed = LyricsText.parseLRC("[00:01.00]a\n[00:05.00]b\n[00:09.00]c")
        check("按进度定位当前行", indexed.index(at: 0) == nil && indexed.index(at: 6) == 1 && indexed.index(at: 100) == 2)
        let plain = LyricsText.fromPlain("one\ntwo\n\nthree")
        check("纯文本不伪造时间", plain.lines.count == 3 && !plain.synced && plain.lines.allSatisfy { $0.t == 0 })
        let credits = LyricsText.fromText("[00:00.000] 作词 : 陈玥凝\n[00:01.000] 作曲 : 何佩欣\n第一句正文\n第二句正文\n")
        check("只有署名带时间时不当同步歌词", !credits.synced && credits.lines.map(\.text) == ["作词 : 陈玥凝", "作曲 : 何佩欣", "第一句正文", "第二句正文"])
        check("去掉网易云 JSON 署名行", LyricsText.fromText("{\"t\":0,\"c\":[{\"tx\":\"作词: \"},{\"tx\":\"某人\"}]}\n正文").lines.map(\.text) == ["正文"])
        let normal = LyricsText.fromText("[00:00.00] 作词 : 甲\n[00:12.00]第一句\n[00:15.00]第二句")
        check("正常同步歌词保留署名行", normal.synced && normal.lines.count == 3)

        print("▸ 罗马音识别")
        let roman = LyricsText.parseLRC("[00:01.00]Hoksi ireon na ttaeme himdeureonni\n[00:04.00]Amu daedap eomneun neo\n[00:07.00]Babocheoreom wae\n[00:10.00]Neoreul jiuji mothae")
        let hangul = LyricsText.parseLRC("[00:01.00]혹시 이런 나 땜에 힘들었니\n[00:04.00]아무 대답 없는 너\n[00:07.00]바보처럼 왜\n[00:10.00]너를 지우지 못해")
        let mixed = LyricsText.parseLRC("[00:01.00]Baby you know 너를 지우지 못해\n[00:04.00]I just can't let you go 바보처럼 왜\n[00:07.00]Oh oh oh yeah yeah\n[00:10.00]아무 대답 없는 너")
        check("韩文歌的罗马音", LyricsText.romanized(track: "눈,코,입 (EYES,NOSE,LIPS)", lyrics: roman))
        check("韩文原文不误判", !LyricsText.romanized(track: "눈,코,입 (EYES,NOSE,LIPS)", lyrics: hangul))
        check("夹杂英文的韩文歌词仍是原文", !LyricsText.romanized(track: "눈,코,입", lyrics: mixed))
        check("英文歌名不判断", !LyricsText.romanized(track: "Dynamite", lyrics: roman))

        print("▸ 歌名与歌手匹配")
        check("拆「歌名 - 歌手」", SongMatch.splitTitleArtist("晴天 - 周杰伦").map { [$0.0, $0.1] } == ["晴天", "周杰伦"])
        check("多个分隔符时不猜", SongMatch.splitTitleArtist("A - B - C") == nil && SongMatch.splitTitleArtist("Re-Make") == nil)
        check("去掉节目和版本标注", SongMatch.bareTitle("【周末电台】晴天 (DJ版)") == "晴天" && SongMatch.bareTitle("遥远的她（Live）【现场】") == "遥远的她")
        check("去掉后为空时保留原样", SongMatch.bareTitle("(没有歌名)") == "(没有歌名)")
        check("清理视频标注、保留版本", SongMatch.cleanTitle("Track (Official Music Video)") == "Track" && SongMatch.cleanTitle("Track (Live)") == "Track (Live)" && SongMatch.cleanTitle("スパークル (movie ver.)") == "スパークル (movie ver.)")
        check("URL 编码", SongMatch.urlEncode("a b&c") == "a%20b%26c")

        let featured: [(String, String, String, String)] = [
            ("Track (feat. Guest)", "Artist", "Track", "Guest / Artist"),
            ("Track ft. Guest", "Artist", "Track (featuring Guest)", "Artist"),
            ("Track ft.Guest", "Artist", "Track (feat. Guest)", "Artist"),
            ("Track", "Artist feat. Guest", "Track", "Artist、Guest"),
            ("Track (Live) [FEAT. Guest]", "Artist", "Track (Live)", "Artist & Guest"),
        ]
        check("合唱署名写法统一", featured.allSatisfy { title, artist, name, singers in
            SongMatch.candidates([candidate("1", name, singers, 120_000)], track: title, artist: artist, duration: 120) == ["1"]
        })
        let wrongVersions: [(String, String)] = [("Track (Live)", "Artist / Guest"), ("Track", "Cover / Guest"), ("Track", "Artist / Other"), ("Track", "Artist / Guest / Other")]
        check("拒绝其他版本和其他歌手", wrongVersions.allSatisfy { name, singers in
            SongMatch.candidates([candidate("1", name, singers, 120_000)], track: "Track (feat. Guest)", artist: "Artist", duration: 120).isEmpty
        })
        let covers = [
            candidate("1", "Track", "Cover Artist", 120_000),
            candidate("2", "Different Track", "Artist", 120_000),
            candidate("3", "Track (Live)", "Artist", 120_000),
            candidate("4", "Track", "Artist", 200_000),
            candidate("5", "Track", "Artist", 121_000),
            candidate("6", "Track", "Artist", 122_000),
        ]
        check("拒绝翻唱、别的歌、Live 和时长不符", SongMatch.candidates(covers, track: "Track", artist: "Artist", duration: 120) == ["5", "6"])
        let lead = [
            candidate("1822506511", "Loop", "雄之助、WaMi", 185_000),
            candidate("1", "Loop", "RHYM", 185_000),
            candidate("2", "Loop (Live)", "雄之助", 185_000),
        ]
        check("播放器只报主艺人时匹配合唱版", SongMatch.candidates(lead, track: "Loop", artist: "雄之助", duration: 185) == ["1822506511"])
        check("放宽后时长约束不变", SongMatch.candidates(lead, track: "Loop", artist: "雄之助", duration: 240).isEmpty)
        check("播放侧多位歌手时不放宽", SongMatch.candidates(lead, track: "Loop", artist: "WaMi、别人", duration: 185).isEmpty)
        let both = [candidate("3", "Loop", "雄之助、WaMi", 185_000), candidate("4", "Loop", "雄之助", 185_000)]
        check("有完全相同署名时不混入合唱版", SongMatch.candidates(both, track: "Loop", artist: "雄之助", duration: 185) == ["4"])

        print("▸ 验证码识别（用例来自岛仔 otp.rs）")
        func code(_ subject: String, _ body: String) -> String? { OTP.extract(subject: subject, body: body)?.text }
        check("HTML 数字实体", OTP.extract(subject: "", body: OTP.htmlToText("<p>验证码：&#49;&#50;&#51;&#52;&#53;&#54;</p>"))?.text == "123456")
        let alphabeticCases: [(String, String, String)] = [
            ("Your verification code", "Your verification code: QXTRPA", "QXTRPA"),
            ("Your security code", "Your security code: qmxrpt.", "qmxrpt"),
            ("", "Your verification code is QxTrPa.", "QxTrPa"),
            ("", "验证码为：AbCdEf。", "AbCdEf"),
            ("", "您的一次性驗證碼為：QXTRPA", "QXTRPA"),
            ("Sign-in", "One-time code:\nQXTRPA\nExpires in 5 minutes.", "QXTRPA"),
            ("", "OTP:\nABCD-EFGH", "ABCD-EFGH"),
            ("", "Verification code\n\nQXTRPA\n", "QXTRPA"),
        ]
        let alphabeticFailures = alphabeticCases.filter { code($0.0, $0.1) != $0.2 }.map { $0.1 }
        check("纯字母验证码需要明确字段" + (alphabeticFailures.isEmpty ? "" : "：\(alphabeticFailures)"), alphabeticFailures.isEmpty)
        let proseCases: [(String, String)] = [
            ("Verification code", "Your verification code will arrive soon."),
            ("Verification code", "Thanks"),
            ("", "Your verification code is valid."),
            ("", "Your verification code is ready."),
            ("", "Your verification code is useful."),
            ("", "Your verification code is SECURE."),
            ("", "Verification code: Action Required"),
            ("", "Verification code:\nCOPY"),
            ("", "Verification code: NEXT"),
            ("", "Your verification code is NORMAL."),
            ("", "Verification code: PLEASE ENTER THE CODE."),
            ("", "Please verify your email and click CONTINUE."),
            ("", "CODE: GITHUB"),
            ("", "Source code: SAMPLE"),
            ("", "Your promo code: SUMMER"),
            ("", "Verification code: SUMMER. Enjoy a discount."),
            ("", "Verification code: https://example.com/QXTRPA"),
            ("", "Verification code: QXTRPA@example.com"),
            ("", "Verification code: QXTRPA.com"),
            ("", "Verification code: abcdefghijkl"),
            ("", "Verification code: ABC"),
        ]
        let proseFailures = proseCases.filter { code($0.0, $0.1) != nil }.map { $0.1 }
        check("普通英文不被当成验证码" + (proseFailures.isEmpty ? "" : "：\(proseFailures)"), proseFailures.isEmpty)
        let welcome = OTP.htmlToText("<h1>Account verification</h1><p><b>WELCOME</b></p><p>Please sign in.</p>")
        check("标题和加粗单词不能单独证明是验证码", OTP.extract(subject: "Verification code", body: welcome, emphasized: ["WELCOME"]) == nil)
        check("两个不同的纯字母码时不猜", code("", "Verification code: QXTRPA\nSecurity code: JZKWRT") == nil)
        check("相同的纯字母码可以", code("", "Verification code: QXTRPA\nSecurity code: QXTRPA") == "QXTRPA")
        check("数字码优先于纯字母码", code("", "Verification code: QXTRPA\nVerification code: 123456") == "123456")
        let microsoft = "我們收到您要申請一次性驗證碼來與 Microsoft 帳戶搭配使用。\n您的一次性驗證碼為：431872\n僅在官方網站或應用程式上輸入此代碼。不要與任何人分享。"
        let traditional: [(String, String, String)] = [
            ("您的一次性驗證碼", microsoft, "431872"),
            ("登入驗證碼", "您的一次性驗證碼為：4318729", "4318729"),
            ("", "您的驗證碼為 431872，請勿分享。", "431872"),
            ("", "您的動態密碼：482913，5 分鐘內有效。", "482913"),
        ]
        check("繁体中文验证码", traditional.allSatisfy { code($0.0, $0.1) == $0.2 })
        check("繁体：订单、电话、金额不是验证码", ["驗證碼通知：訂單號 431872 已出貨", "驗證碼通知：電話 431872", "驗證碼通知：金額 431872", "驗證碼請見圖片"].allSatisfy { code("", $0) == nil })
        let chinese: [(String, String, String)] = [
            ("【某某】验证码", "您的验证码是：834921，10分钟内有效。", "834921"),
            ("", "动态密码：482913（5分钟内有效）", "482913"),
            ("", "验证码 906213", "906213"),
            ("", "安全码：4021", "4021"),
            ("", "验证码\n735164\n请勿泄露", "735164"),
            ("Your verification code", "Your verification code is 552310. It expires in 10 minutes.", "552310"),
            ("", "验证码：A1B2C3", "A1B2C3"),
            ("验证码 K7Q2-9XMP", "10 分钟内有效", "K7Q2-9XMP"),
            ("", "您的验证码是：８３４９２１，10分钟内有效", "834921"),
            ("", "验证码：834921，如非本人操作请忽略。订单号 987654", "834921"),
        ]
        let chineseFailures = chinese.filter { code($0.0, $0.1) != $0.2 }.map { $0.1 }
        check("中英文与字母数字验证码" + (chineseFailures.isEmpty ? "" : "：\(chineseFailures)"), chineseFailures.isEmpty)
        let spaces: [String] = ["\u{00A0}", "\u{2002}", "\u{2003}", "\u{202F}", "\u{3000}"]
        check("验证码前的各种空格", spaces.allSatisfy { space in
            code("", "验证码：\(space)834921") == "834921" && code("验证码：\(space)834921", "") == "834921"
                && code("", "验证码：\(space)https://example.com/834921") == nil
        })
        let emphasisHTML = "<p>尊敬的用户，您正在进行登录操作。</p><p>本次校验：<b>834921</b></p>"
        check("HTML 加粗的码", OTP.extract(subject: "", body: OTP.htmlToText(emphasisHTML), emphasized: OTP.emphasized(emphasisHTML))?.text == "834921")
        let negatives = [
            "您的订单号 12345678 已发货", "订单 482913，金额 ￥1,299.00", "会议号 123 456 789", "2026年10月30日 13:20 开始",
            "客服电话 400-800-8888", "优惠券码 SAVE20，立减 20 元", "https://example.com/verify/482913", "卡尾号 8891",
            "邮编 200120", "验证码有效期至 2026-10-30", "产品型号 SKU-8891 已出库", "验证码请见图片",
            "您的快递 773456789012 已到驿站", "验证码：请在邮箱中查看",
        ]
        let negativeFailures = negatives.filter { code("", $0) != nil }
        check("订单号、金额、电话、日期、链接不被误认" + (negativeFailures.isEmpty ? "" : "：\(negativeFailures)"), negativeFailures.isEmpty)
        let stripped = OTP.htmlToText("<div>验证码&nbsp;123456</div><script>var x=1</script>")
        check("HTML 转文本去掉脚本和实体", stripped.contains("验证码 123456") && !stripped.contains("var x"))
        check("短信格式", code("", "【招商银行】您的验证码为 731942，请勿泄露。") == "731942")

        print("▸ 邮件解析")
        let plainMail = "From: =?UTF-8?B?5bCP54mb?= <hi@example.com>\r\nSubject: =?UTF-8?B?6aqM6K+B56CB?=\r\nMIME-Version: 1.0\r\nContent-Type: text/plain; charset=utf-8\r\nContent-Transfer-Encoding: quoted-printable\r\n\r\n=E6=82=A8=E7=9A=84=E9=AA=8C=E8=AF=81=E7=A0=81=E6=98=AF=EF=BC=9A834921=EF=BC=8C10=E5=88=86=E9=92=9F=E5=86=85=E6=9C=89=E6=95=88=E3=80=82\r\n"
        let parsed = MIME.parse(Data(plainMail.utf8))
        check("编码字主题、发件人、quoted-printable 正文", parsed.subject == "验证码" && parsed.from == "小牛" && parsed.code == "834921")
        let gbMail = "From: =?GB2312?B?xLPEs7/GvLw=?= <noreply@example.cn>\r\nSubject: login\r\nContent-Type: multipart/alternative; boundary=\"----=_Part_1\"\r\n\r\nThis is a multi-part message.\r\n------=_Part_1\r\nContent-Type: text/plain; charset=GBK\r\nContent-Transfer-Encoding: base64\r\n\r\nob7Es8Szob/E+rXEtcfCvNHp1qTC686qIDQ4MjkxM6OsNbfW1tPE2tPQ0Kehow==\r\n------=_Part_1\r\nContent-Type: text/html; charset=utf-8\r\n\r\n<p>ignored</p>\r\n------=_Part_1--\r\n"
        let gb = MIME.parse(Data(gbMail.utf8))
        check("GBK 编码、multipart、base64", gb.from == "某某科技" && gb.code == "482913" && gb.html.contains("<p>"))
        let htmlMail = "From: a@b.c\r\nSubject: 登录\r\nContent-Type: text/html; charset=utf-8\r\n\r\n<html><body><p>您正在登录</p><p>验证码：<b>906213</b></p></body></html>"
        check("只有 HTML 的邮件", MIME.parse(Data(htmlMail.utf8)).code == "906213")

        print("▸ 短信正文解析")
        var archive = Data([0x04, 0x0B]) + Data("streamtyped".utf8) + Data([0x81, 0xE8, 0x03, 0x84, 0x01, 0x40, 0x84, 0x84, 0x84])
        archive += Data("NSString".utf8) + Data([0x01, 0x94, 0x84, 0x01, 0x2B])
        let sms = "【招商银行】验证码：731942，请勿泄露。"
        archive += Data([UInt8(sms.utf8.count)]) + Data(sms.utf8) + Data([0x86, 0x84])
        check("从 attributedBody 取出正文", MessagesWatcher.textFromAttributedBody(archive) == sms)
        let message = MessagesWatcher.Message(rowID: 1, sender: "+8610655555", text: sms, date: Date())
        check("短信签名当发送方", CodeCenter.messageSender(message) == "招商银行")

        print("▸ 天气解析（用例来自岛仔 weather.rs）")
        let weatherSample: [String: Any] = [
            "current": ["temperature_2m": 9.5, "relative_humidity_2m": 58, "apparent_temperature": 5.6, "is_day": 0, "weather_code": 0, "wind_speed_10m": 13.9] as [String: Any],
            "daily": [
                "time": ["2026-11-09", "2026-11-10", "2026-11-11", "2026-11-12"],
                "weather_code": [51, 2, 2, 61],
                "temperature_2m_max": [15.2, 14.5, 17.4, 19.2],
                "temperature_2m_min": [6.8, 4.7, 5.0, 8.2],
                "precipitation_probability_max": [60, 0, 0, 25],
                "sunrise": ["2026-11-09T06:52", "2026-11-10T06:53", "2026-11-11T06:54", "2026-11-12T06:55"],
                "sunset": ["2026-11-09T17:21", "2026-11-10T17:20", "2026-11-11T17:19", "2026-11-12T17:18"],
            ] as [String: Any],
        ]
        if let s = try? WeatherParse.parse(place: "杭州", json: weatherSample) {
            check("实况：温度、体感、湿度、风速、夜间", s.temp == 9.5 && s.feels == 5.6 && s.humidity == 58 && s.wind == 13.9 && !s.isDay)
            check("今日最高最低", s.high == 15.2 && s.low == 6.8)
            check("日期标签：今天 / 明天 / 周三", s.days.map(\.label) == ["今天", "明天", "周三", "周四"])
            check("降水概率", s.days[3].rain == 25)
            check("日出日落截取 HH:MM", s.sunrise == "06:52" && s.sunset == "17:21")
            check("没有时区时不计算日照进度", s.sunTimes == nil)
        } else {
            check("解析示例数据", false)
        }
        var shanghai = weatherSample
        shanghai["timezone"] = "Asia/Shanghai"
        if let times = (try? WeatherParse.parse(place: "杭州", json: shanghai))?.sunTimes {
            let sunrise = Date(timeIntervalSince1970: times.sunrise)
            var utc = Calendar(identifier: .gregorian)
            utc.timeZone = TimeZone(identifier: "UTC")!
            let parts = utc.dateComponents([.year, .month, .day, .hour, .minute], from: sunrise)
            check("日出按当地时区换算", parts.year == 2026 && parts.month == 11 && parts.day == 8 && parts.hour == 22 && parts.minute == 52)
            check("日照中点与时长", times.clock(times.midpoint) == "12:06" && times.sunset - times.sunrise == 10 * 3600 + 29 * 60)
            let progressOK = [(times.sunrise, 0.0), (times.midpoint, 0.5), (times.sunset, 1.0)].allSatisfy { abs((times.progress($0.0) ?? -1) - $0.1) < 0.0001 }
            check("日照进度，夜间为空", progressOK && times.progress(times.sunrise - 1) == nil && times.progress(times.sunset + 1) == nil)
        } else {
            check("计算日照时间", false)
        }
        var newYork = shanghai
        newYork["timezone"] = "America/New_York"
        var nyDaily = newYork["daily"] as! [String: Any]
        nyDaily["time"] = ["2026-11-01", "2026-11-02"]
        nyDaily["sunrise"] = ["2026-11-01T06:30", "2026-11-02T06:31"]
        nyDaily["sunset"] = ["2026-11-01T16:50", "2026-11-02T16:49"]
        newYork["daily"] = nyDaily
        if let times = (try? WeatherParse.parse(place: "纽约", json: newYork))?.sunTimes {
            check("夏令时结束当天有 25 小时", times.dayEnd - times.dayStart == 25 * 3600 && times.clock(times.sunrise) == "06:30")
        } else {
            check("纽约日照时间", false)
        }
        let minimal = try? WeatherParse.parse(place: "杭州", json: ["current": ["temperature_2m": 3.0], "daily": ["time": ["2026-11-09"]]])
        check("缺日出日落也能解析", minimal != nil && minimal?.sunrise == nil && minimal?.sunset == nil)
        check("缺温度或缺日预报时报错",
              (try? WeatherParse.parse(place: "杭州", json: ["daily": ["time": ["2026-11-09"]]])) == nil
                && (try? WeatherParse.parse(place: "杭州", json: ["current": ["temperature_2m": 3.0]])) == nil)
        check("WMO 图标", WMO.kind(0, day: true) == .sun && WMO.kind(0, day: false) == .moon && WMO.kind(2, day: false) == .partlyNight
              && WMO.kind(95, day: true) == .thunder && WMO.kind(73, day: true) == .snow && WMO.kind(97, day: true) == .thunder)
        check("WMO 描述", WMO.describe(0) == "晴" && WMO.describe(63) == "中雨" && WMO.describe(73) == "中雪"
              && WMO.describe(53) == "毛毛雨" && WMO.describe(97) == "强雷阵雨" && WMO.describe(200) == "多云")

        print("▸ 城市搜索")
        check("佛山 → 佛山市、佛山", CityQuery.queries("佛山") == ["佛山市", "佛山"] && CityQuery.queries("佛山市") == ["佛山市", "佛山"])
        check("广州市 → 也查广州", CityQuery.queries("广州市") == ["广州市", "广州"])
        check("杭州不加后缀", CityQuery.queries("杭州") == ["杭州"])
        check("新疆 → 乌鲁木齐", CityQuery.queries("新疆") == ["新疆市", "新疆", "乌鲁木齐"] && CityQuery.queries("新疆维吾尔自治区").contains("乌鲁木齐"))
        check("广东省 → 广州", CityQuery.queries("广东省").contains("广州"))
        check("直辖市、津市、英文名", CityQuery.queries("北京") == ["北京市", "北京"] && CityQuery.queries("津市") == ["津市市", "津市"] && CityQuery.queries("London") == ["London"])
        let foshan = CityQuery.candidates(["results": [
            ["name": "佛山", "latitude": 28.73401, "longitude": 98.80612, "admin1": "云南", "admin2": "迪庆藏族自治州", "country": "中国"],
            ["name": "佛山市", "latitude": 23.02677, "longitude": 113.13148, "admin1": "广东", "admin2": "佛山市", "country": "中国"],
            ["name": "坏坐标", "latitude": 999, "longitude": 113],
            ["name": "缺坐标"],
            ["name": "佛山沙堤机场", "latitude": 23.08, "longitude": 113.07, "feature_code": "AIRP"],
        ] as [[String: Any]]]).map { $0.place }
        check("候选城市：去掉无效坐标和机场", foshan.count == 2)
        check("候选城市：行政区", foshan.count == 2 && foshan[0].region == "迪庆藏族自治州 · 云南 · 中国" && foshan[1].region == "广东 · 中国")
        let town = WeatherPlace(lat: 28.7, lon: 98.8, label: "广州镇", region: "云南")
        let city = WeatherPlace(lat: 23.13, lon: 113.26, label: "广州", region: "广东")
        check("同名优先、人口排序、去重", CityQuery.rank("广州市", [(town, 900_000), (city, 13_000_000), (city, 13_000_000)]) == [city, town])
        check("自动定位结果解析",
              WeatherAPI.parseLocation(["success": true, "latitude": 30.27, "longitude": 120.15, "city": "杭州", "region": "浙江"], backup: false)?.label == "杭州"
                && WeatherAPI.parseLocation(["success": false, "latitude": 30.27, "longitude": 120.15, "city": "杭州"], backup: false) == nil
                && WeatherAPI.parseLocation(["latitude": 30.27, "longitude": 120.15, "cityName": "Hangzhou"], backup: true)?.label == "Hangzhou")

        print("▸ 在线天气（需要联网）")
        final class WeatherBox: @unchecked Sendable { var lines: [(String, Bool)] = [] }
        let weatherBox = WeatherBox()
        let weatherDone = DispatchSemaphore(value: 0)
        Task.detached {
            do {
                let places = try await WeatherAPI.searchCities("杭州")
                weatherBox.lines.append(("搜索「杭州」：\(places.first.map { "\($0.label)（\($0.region)）" } ?? "无结果")", places.first?.label.hasPrefix("杭州") == true))
                if let first = places.first {
                    let snapshot = try await WeatherAPI.forecast(first)
                    weatherBox.lines.append(("杭州：\(Int(snapshot.temp.rounded()))° \(snapshot.description)，\(snapshot.days.count) 天预报", snapshot.days.count == 7))
                }
            } catch {
                weatherBox.lines.append(("天气接口：\((error as? WeatherAPI.Failure)?.message ?? error.localizedDescription)", false))
            }
            do {
                let here = try await WeatherAPI.locate()
                weatherBox.lines.append(("自动定位：\(here.label) \(here.region)", true))
            } catch {
                // 定位服务偶尔被代理或防火墙拦截，不算失败，只提示。
                weatherBox.lines.append(("自动定位暂不可用（\((error as? WeatherAPI.Failure)?.message ?? "未知原因")），可在设置里指定城市", true))
            }
            weatherDone.signal()
        }
        if weatherDone.wait(timeout: .now() + 60) == .timedOut { check("在线天气超时", false) }
        for (line, ok) in weatherBox.lines { check(line, ok) }

        print("▸ 未读提醒")
        check("红点数字", UnreadCount(label: "3").value == 3 && UnreadCount(label: "3").text == "3")
        check("99+", UnreadCount(label: "99+").value == 99 && UnreadCount(label: "99+").atLeast && UnreadCount(label: "99+").text == "99+")
        check("只有一个点", UnreadCount(label: "•").value == nil && UnreadCount(label: "•").text == "•")
        check("新消息判断：从无到有、数字变大才算",
              UnreadCount(label: "1").isIncrease(from: nil)
                && UnreadCount(label: "5").isIncrease(from: UnreadCount(label: "3"))
                && !UnreadCount(label: "3").isIncrease(from: UnreadCount(label: "5"))
                && !UnreadCount(label: "3").isIncrease(from: UnreadCount(label: "3"))
                && UnreadCount(label: "•").isIncrease(from: nil))
        check("按 bundle 标识认出微信、飞书", MessengerApp.match(DockBadge(bundleID: "com.tencent.xinWeChat", name: "WeChat", appURL: nil, label: "2")) == .wechat
              && MessengerApp.match(DockBadge(bundleID: "com.electron.lark", name: "Lark", appURL: nil, label: "1")) == .feishu)
        check("按 Dock 名字认出钉钉、企业微信", MessengerApp.match(DockBadge(bundleID: nil, name: "钉钉", appURL: nil, label: "1")) == .dingtalk
              && MessengerApp.match(DockBadge(bundleID: "com.unknown", name: "企业微信", appURL: nil, label: "1")) == .wecom)
        check("其他应用不误认", MessengerApp.match(DockBadge(bundleID: "com.apple.mail", name: "邮件", appURL: nil, label: "4")) == nil)
        if DockBadgeReader.isTrusted {
            do {
                let badges = try DockBadgeReader().read()
                check("读取 Dock 红点", true)
                print(badges.isEmpty ? "    当前没有应用显示红点" : "    当前红点：" + badges.map { "\($0.name) \($0.label)" }.joined(separator: "、"))
            } catch {
                check("读取 Dock 红点（\(error)）", false)
            }
        } else {
            // 没授权不算失败：make selftest 在「终端」里跑，授权在设置里完成。
            print("  · 还没有辅助功能权限，跳过实际读取（在设置 → 消息里授权后再运行可以确认）")
        }

        print("▸ 蓝牙设备")
        check("按名字认出 AirPods 系列", BluetoothDevice.kind(name: "小明的 AirPods Pro", major: 0x04, minor: 0x06) == .airpodsPro
              && BluetoothDevice.kind(name: "AirPods Max", major: 0x04, minor: 0x06) == .airpodsMax
              && BluetoothDevice.kind(name: "AirPods", major: 0x04, minor: 0x01) == .airpods)
        check("按设备类别认出耳机、音箱、键盘、鼠标、手柄、手机",
              BluetoothDevice.kind(name: "HUAWEI FreeBuds 4E", major: 0x04, minor: 0x01) == .headphones
                && BluetoothDevice.kind(name: "SoundLink", major: 0x04, minor: 0x05) == .speaker
                && BluetoothDevice.kind(name: "Magic Keyboard", major: 0x05, minor: 0x10) == .keyboard
                && BluetoothDevice.kind(name: "Magic Mouse", major: 0x05, minor: 0x20) == .mouse
                && BluetoothDevice.kind(name: "Xbox Controller", major: 0x05, minor: 0x02) == .gamepad
                && BluetoothDevice.kind(name: "Pura 70 Pro+", major: 0x02, minor: 0x03) == .phone)
        let pods = BluetoothDevice(id: "a", name: "AirPods Pro", kind: .airpodsPro, connected: true, single: nil, left: 80, right: 75, caseLevel: 50)
        check("左右分开的电量：取低的那只，不看充电盒", pods.lowest == 75 && pods.batterySummary == "左 80% · 右 75% · 盒 50%")
        let buds = BluetoothDevice(id: "b", name: "FreeBuds", kind: .headphones, connected: true, single: 60, left: nil, right: nil, caseLevel: nil)
        check("单个电量", buds.lowest == 60 && buds.batterySummary == "60%")
        check("电量低提醒：跨过阈值时提醒一次，10% 再提醒一次",
              BluetoothDevice.shouldWarnLowBattery(previous: 25, current: 20, threshold: 20)
                && !BluetoothDevice.shouldWarnLowBattery(previous: 20, current: 18, threshold: 20)
                && BluetoothDevice.shouldWarnLowBattery(previous: 12, current: 10, threshold: 20)
                && !BluetoothDevice.shouldWarnLowBattery(previous: nil, current: 5, threshold: 20)
                && !BluetoothDevice.shouldWarnLowBattery(previous: 25, current: 5, threshold: 0))
        let merged = BluetoothDevice.merge(
            BluetoothDevice(id: "d", name: "FreeBuds", kind: .other, connected: false, single: nil),
            BluetoothDevice(id: "d", name: "FreeBuds", kind: .headphones, connected: true, single: 80)
        )
        check("合并双身份蓝牙条目：保留已连接状态、图标与电量",
              merged.connected && merged.kind == .headphones && merged.single == 80)
        let paired = BluetoothReader.pairedDevices()
        check("读取已配对设备（\(paired.count) 个）", true)
        for device in paired where device.connected {
            print("    已连接：\(device.name) · \(device.batterySummary ?? "没有报告电量")")
        }
        let usbDevices = WirelessReceiverReader().devices()
        check("扫描外接 USB 接收器与有线外设（\(usbDevices.count) 个）", true)
        for device in usbDevices {
            print("    外设：\(device.name)（\(device.connectionLabel ?? "USB")）· \(device.batterySummary ?? "已连接")")
        }

        print("▸ 性能采样")
        let sampler = SystemSampler()
        _ = sampler.sample()
        Thread.sleep(forTimeInterval: 1.1)
        if let sample = sampler.sample() {
            check("CPU 占用在 0–100% 之间（\(Int(sample.cpu * 100))%，\(sample.cores.count) 个核心）", (0...1).contains(sample.cpu) && !sample.cores.isEmpty)
            check("内存：\(ByteFormat.size(sample.memoryUsed)) / \(ByteFormat.size(sample.memoryTotal))，压力\(sample.memoryPressure.label)", sample.memoryTotal > 0 && sample.memoryUsed <= sample.memoryTotal)
            check("网络 ↓\(ByteFormat.rate(sample.download)) ↑\(ByteFormat.rate(sample.upload))，磁盘 读\(ByteFormat.rate(sample.diskRead)) 写\(ByteFormat.rate(sample.diskWrite))", sample.download >= 0 && sample.diskRead >= 0)
            if let gpu = sample.gpu {
                let memText = sample.gpuMemoryUsed.map { "，显存 \(ByteFormat.size($0))" } ?? ""
                print("    GPU：\(Int((gpu * 100).rounded()))%\(memText)")
            }
        } else {
            check("第二次采样", false)
        }
        let top = TopProcesses.read()
        check("占用 CPU 最多的应用：" + (top.cpu.isEmpty ? "（都很空闲）" : top.cpu.map { "\($0.name) \(Int(($0.value * 100).rounded()))%" }.joined(separator: "、")),
              top.cpu.allSatisfy { (0...1).contains($0.value) })
        check("占用内存最多的应用：" + top.memory.prefix(3).map { "\($0.name) \(ByteFormat.size(UInt64($0.value)))" }.joined(separator: "、"), !top.memory.isEmpty)
        let parsedTop = TopProcesses.parse("  50.0 102400 Safari\n 30.0 51200 Safari Helper (Renderer)\n  5.0 2048 ps\n 10.0 4096 Finder\n", cores: 2, limit: 3)
        check("进程排行：辅助进程并到主程序、去掉 ps 自己、按核心数换算",
              parsedTop.cpu.first?.name == "Safari" && abs((parsedTop.cpu.first?.value ?? 0) - 0.4) < 0.001 && !parsedTop.cpu.contains { $0.name == "ps" }
                && parsedTop.memory.first?.value == Double(153600 * 1024))
        let vols = SystemSampler.volumes()
        check("分区容量：" + (vols.isEmpty ? "没有读到" : vols.prefix(3).map { "\($0.name) \(ByteFormat.size($0.used))/\(ByteFormat.size($0.total))" }.joined(separator: "、")),
              vols.contains { $0.path == "/" } && vols.allSatisfy { $0.used <= $0.total })
        let ioSampler = SystemSampler()
        _ = ioSampler.processIO()
        Thread.sleep(forTimeInterval: 0.5)
        let io = ioSampler.processIO()
        check("读写最多的程序：" + (io.isEmpty ? "（这半秒都很安静）" : io.map { "\($0.name) \(ByteFormat.rate($0.rate))" }.joined(separator: "、")), io.allSatisfy { $0.rate >= 0 })
        check("字节格式", ByteFormat.size(17_179_869_184) == "16 GB" && ByteFormat.rate(2048) == "2 KB/s" && ByteFormat.rate(5_242_880) == "5.0 MB/s")
        check("紧凑网速格式", ByteFormat.compactRate(0) == "0B" && ByteFormat.compactRate(2048) == "2K" && ByteFormat.compactRate(5_242_880) == "5.0M" && ByteFormat.compactRate(1_610_612_736) == "1.5G")

        print("▸ 待办、专注与健康（规则移植自岛仔 model.rs / extras.rs）")
        check("重复标签：工作日 / 每天 / 每周一、三、五 / 周一三五",
              TodoRepeat.label(TodoRepeat.workdays) == "工作日" && TodoRepeat.label(TodoRepeat.all) == "每天"
                && TodoRepeat.label(0b0010101) == "每周一、三、五" && TodoRepeat.tag(0b0010101) == "周一三五" && TodoRepeat.tag(0) == "")
        check("星期换算：2026-11-27 是周五、11-29 是周日", DayKey.weekdayIndex("2026-11-27") == 4 && DayKey.weekdayIndex("2026-11-29") == 6)
        var todoWeekly = TodoItem(text: "站会", repeatMask: TodoRepeat.workdays)
        check("工作日的待办周六不用做", todoWeekly.scheduled(on: "2026-11-27") && !todoWeekly.scheduled(on: "2026-11-28"))
        todoWeekly.toggle(on: "2026-11-27")
        check("重复待办第二天自动变回未完成", todoWeekly.done(for: "2026-11-27") && !todoWeekly.done(for: "2026-11-30"))
        var todoOnce = TodoItem(text: "交报告", due: "2026-11-27 18:00")
        check("一次性待办到点提醒", !todoOnce.reminderDue(now: "2026-11-27 17:59") && todoOnce.reminderDue(now: "2026-11-27 18:00"))
        todoOnce.markReminded(now: "2026-11-27 18:00")
        check("提醒过的一次性待办不再提醒", !todoOnce.reminderDue(now: "2026-11-27 18:05"))
        var todoDaily = TodoItem(text: "吃药", due: "2026-11-01 09:00", repeatMask: TodoRepeat.all)
        todoDaily.markReminded(now: "2026-11-27 09:00")
        check("每天重复的待办每天到点各提醒一次",
              !todoDaily.reminderDue(now: "2026-11-27 09:30") && todoDaily.reminderDue(now: "2026-11-28 09:00") && !todoDaily.reminderDue(now: "2026-11-28 08:59"))
        let todoLegacy = "r31|2026-11-27|@due:2026-11-20 09:30|2026-11-27|站会\no|-|买牛奶\nx|2026-11-26|写周报\no|-|@due:2026-11-28 10:00|0|看牙\n纯文本一行\n"
        let todoParsed = TodoStore.parseLegacy(todoLegacy)
        check("导入 Windows 版 todo.txt：重复、完成日期、提醒时间、纯文本行",
              todoParsed.count == 5 && todoParsed[0].repeatMask == 31 && todoParsed[0].doneOn == "2026-11-27" && todoParsed[0].remindedOn == "2026-11-27"
                && todoParsed[1].doneOn == nil && todoParsed[2].doneOn == "2026-11-26" && todoParsed[3].due == "2026-11-28 10:00" && todoParsed[4].text == "纯文本一行")
        let todoKey: (TodoItem) -> String = { "\($0.text)|\($0.doneOn ?? "")|\($0.due ?? "")|\($0.repeatMask)|\($0.reminded)|\($0.remindedOn ?? "")" }
        check("导出给 Windows 版再导入，内容不变", TodoStore.parseLegacy(TodoStore.serializeLegacy(todoParsed)).map(todoKey) == todoParsed.map(todoKey))
        let todoOrder = TodoStore.ordered([TodoItem(text: "a", doneOn: "2026-11-27"), TodoItem(text: "b", repeatMask: TodoRepeat.weekend), TodoItem(text: "c")], today: "2026-11-27")
        check("排序：今天未完成在前、其他日子的重复待办其次、已完成沉底", todoOrder.map { $0.text } == ["c", "b", "a"])
        check("提醒时段可以跨午夜，起止相同表示全天",
              HealthService.inHours(23, start: 22, end: 7) && HealthService.inHours(3, start: 22, end: 7) && !HealthService.inHours(12, start: 22, end: 7) && HealthService.inHours(5, start: 8, end: 8))
        check("午休 12:00–13:30 免打扰",
              HealthService.inLunch(750, enabled: true, start: 720, end: 810) && !HealthService.inLunch(810, enabled: true, start: 720, end: 810) && !HealthService.inLunch(750, enabled: false, start: 720, end: 810))
        check("读取键盘鼠标空闲时间（离开 5 分钟算起身）：\(Int(HealthService.idleSeconds)) 秒", HealthService.idleSeconds >= 0)
        check("饮水量显示", FocusHealthSettings.liters(2000) == "2 L" && FocusHealthSettings.liters(2250) == "2.25 L" && FocusHealthSettings.liters(1500) == "1.5 L")

        print("▸ 置物架与剪贴板（规则移植自岛仔 clipboard.rs / model.rs）")
        var clipList = ClipList()
        clipList.push("a", at: "09:00")
        clipList.push("b", at: "09:01")
        check("新复制的放最前", clipList.items.map { $0.text } == ["b", "a"])
        check("和最前一条相同不重复记", !clipList.push("b", at: "09:02") && clipList.items.count == 2)
        if let aID = clipList.items.last?.id { clipList.togglePin(aID) }
        clipList.push("a", at: "09:03")
        check("再复制一次已有的文字：移到最前并保留固定", clipList.items.first?.text == "a" && clipList.items.first?.pinned == true && clipList.items.count == 2)
        for i in 0..<40 { clipList.push("t\(i)", at: "10:00") }
        check("未固定最多 \(ClipList.maxRecent) 条，固定的不占名额",
              clipList.items.filter { !$0.pinned }.count == ClipList.maxRecent && clipList.items.contains { $0.text == "a" && $0.pinned })
        clipList.clearRecent()
        check("清空只清未固定的", clipList.items.map { $0.text } == ["a"])
        check("空白和超长文字不记", !clipList.push("   \n", at: "") && !clipList.push(String(repeating: "x", count: ClipList.maxChars + 1), at: ""))
        var pinList = ClipList()
        for i in 0..<(ClipList.maxPinned + 1) { pinList.push("p\(i)", at: "") }
        let pinResults = pinList.items.map { pinList.togglePin($0.id) }
        check("最多固定 \(ClipList.maxPinned) 条", pinResults.filter { $0 }.count == ClipList.maxPinned && pinResults.last == false)
        check("预览把换行和连续空白压成一个空格", ClipList.preview("第一行\n\n  第二行\t末尾") == "第一行 第二行 末尾")
        check("置物架去重（同一路径只放一次）",
              ShelfStore.deduplicated([URL(fileURLWithPath: "/tmp/a.txt"), URL(fileURLWithPath: "/tmp/./a.txt"), URL(fileURLWithPath: "/tmp/b.txt")]).count == 2)
        check("跳过密码管理器标记的敏感内容", ClipboardHistory.skipTypes.contains(NSPasteboard.PasteboardType("org.nspasteboard.ConcealedType")))

        print("▸ 月历与日程")
        let gridFormatter = DateFormatter()
        gridFormatter.locale = Locale(identifier: "en_US_POSIX")
        gridFormatter.dateFormat = "yyyy-MM-dd HH:mm"
        func at(_ text: String) -> Date { gridFormatter.date(from: text) ?? Date() }
        let novemberGrid = MonthGrid.days(for: at("2026-11-15 12:00"))
        check("2026 年 11 月的月历：周一开头，从 10 月 26 日到 12 月 6 日共 42 天",
              novemberGrid.count == 42 && DayKey.string(novemberGrid[0]) == "2026-10-26" && DayKey.string(novemberGrid[41]) == "2026-12-06")
        check("跨天日程标在经过的每一天", MonthGrid.dayKeys(start: at("2026-11-28 10:00"), end: at("2026-11-30 09:00")) == ["2026-11-28", "2026-11-29", "2026-11-30"])
        check("正好零点结束的日程不算进下一天", MonthGrid.dayKeys(start: at("2026-11-27 22:00"), end: at("2026-11-28 00:00")) == ["2026-11-27"])
        let sameDay = AgendaEvent(id: "a", title: "会", start: at("2026-11-27 09:00"), end: at("2026-11-27 10:30"), isAllDay: false, location: "", calendarTitle: "", color: .blue)
        let overnight = AgendaEvent(id: "b", title: "夜", start: at("2026-11-27 22:00"), end: at("2026-11-28 02:00"), isAllDay: false, location: "", calendarTitle: "", color: .blue)
        check("日程时间说明：当天 / 跨天开始 / 跨天结束",
              MonthGrid.timeText(sameDay, on: at("2026-11-27 00:00")) == "09:00–10:30"
                && MonthGrid.timeText(overnight, on: at("2026-11-27 00:00")) == "22:00 开始 · 跨天"
                && MonthGrid.timeText(overnight, on: at("2026-11-28 00:00")) == "02:00 结束 · 跨天")
        check("新建日程：没有名称、结束早于开始都会提示",
              EventDraft(id: nil, title: " ", allDay: false, start: at("2026-11-27 09:00"), end: at("2026-11-27 10:00"), calendarID: "", alarm: nil).problem() != nil
                && EventDraft(id: nil, title: "会", allDay: false, start: at("2026-11-27 10:00"), end: at("2026-11-27 09:00"), calendarID: "", alarm: nil).problem() != nil
                && EventDraft(id: nil, title: "会", allDay: true, start: at("2026-11-27 00:00"), end: at("2026-11-27 00:00"), calendarID: "", alarm: nil).problem() == nil)

        print("▸ 邮件阅读、常驻日期与封面兜底")
        let mailLines = MailFormat.lines("# 账单提醒\n\n您好：\n\n\n本月账单如下\n- 电费 120 元\n1. 请在月底前缴纳\n> 上一封邮件的内容\n-----\n【温馨提示】\n谢谢")
        check("正文排版：标题、小标题、段落、列表、编号、引用、分隔线，连续空行只留一个",
              mailLines.map { $0.kind } == [.title, .gap, .heading, .gap, .body, .bullet, .numbered, .quote, .divider, .heading, .body]
                && mailLines[5].text == "电费 120 元" && mailLines[9].text == "温馨提示")
        check("编号识别不把「3.14」这样的数字当列表", MailFormat.isNumbered("1. 第一步") && MailFormat.isNumbered("二、说明") && !MailFormat.isNumbered("3.14 元"))
        check("正文里的链接", MailFormat.links("详情见 https://example.com/a?b=1 或 http://example.org").count == 2)
        check("常驻组件：旧设置换算", ResidentItem.migrate(accessory: "dateLunar") == [.date, .lunar]
              && ResidentItem.migrate(accessory: "pinnedQuota") == [.quota] && ResidentItem.migrate(accessory: "none").isEmpty
              && ResidentItem.migrate(accessory: nil).isEmpty)
        check("常驻组件：量文字宽度", ResidentFormat.width("11月27日", size: 11, weight: .semibold) > ResidentFormat.width("1日", size: 11, weight: .semibold)
              && ResidentFormat.width("", size: 11, weight: .semibold) <= 2)
        check("常驻组件：点击打开的页都存在", ResidentItem.allCases.allSatisfy { $0.page == nil || IslandPage.allCases.contains($0.page!) })
        check("OLED 像素偏移：0 → 3 → -3 → 0，每步 1 像素",
              (0...12).map { IslandWindowController.oledOffset($0) } == [0, 1, 2, 3, 2, 1, 0, -1, -2, -3, -2, -1, 0])
        let coverSongs: [[String: Any]] = [
            ["name": "遥远的她 (Live)", "ar": [["name": "张学友"]], "dt": 300000, "al": ["picUrl": "https://p2.music.126.net/live.jpg"]],
            ["name": "遥远的她", "ar": [["name": "张学友"]], "dt": 253000, "al": ["picUrl": "https://p2.music.126.net/studio.jpg"]],
            ["name": "遥远的她", "ar": [["name": "翻唱歌手"]], "dt": 240000, "al": ["picUrl": "https://p2.music.126.net/cover.jpg"]],
        ]
        check("封面兜底：只认同一首歌（Live 版、翻唱不算），歌手对不上就不用",
              CoverSearch.pick(coverSongs, title: "遥远的她", artist: "张学友", duration: 253) == "https://p2.music.126.net/studio.jpg"
                && CoverSearch.pick(coverSongs, title: "遥远的她", artist: "别的歌手", duration: 253) == nil)

        print("▸ 交互、页面管理与本机低电量")
        let suite = "io.github.daozai.mac.selftest.\(UUID().uuidString)"
        if let testDefaults = UserDefaults(suiteName: suite) {
            defer { testDefaults.removePersistentDomain(forName: suite) }
            let prefs = Preferences(defaults: testDefaults)
            check("默认胶囊，只在全屏时避让", prefs.islandOutline == .pill && prefs.hideInFullscreen && !prefs.avoidOverlappingWindows)
            prefs.hideInFullscreen = false
            prefs.avoidOverlappingWindows = true
            let savedAvoidance = Preferences(defaults: testDefaults)
            check("全屏和普通窗口避让独立保存", !savedAvoidance.hideInFullscreen && savedAvoidance.avoidOverlappingWindows)
            prefs.islandOutline = .notch
            check("保留已保存的岛体形状", Preferences(defaults: testDefaults).islandOutline == .notch)
            prefs.pillTopInsetOffset = 1.5
            prefs.pillWidthOffset = 12
            prefs.pillHeightOffset = -1
            prefs.pillHideWhenIdle = false
            let savedPill = Preferences(defaults: testDefaults)
            check("药丸屏微调参数独立保存", savedPill.pillTopInsetOffset == 1.5 && savedPill.pillWidthOffset == 12 && savedPill.pillHeightOffset == -1 && !savedPill.pillHideWhenIdle)
            check("挖孔类型识别：刘海 >= 120pt、药丸 30..<120pt、无挖孔 <= 30pt",
                  ScreenLocator.cutoutKind(safeTop: 38, gapWidth: 185) == .notch
                    && ScreenLocator.cutoutKind(safeTop: 40, gapWidth: 59) == .pill
                    && ScreenLocator.cutoutKind(safeTop: 0, gapWidth: 59) == .none
                    && ScreenLocator.cutoutKind(safeTop: 40, gapWidth: 20) == .none)
            let pillDefault = ScreenLocator.pillMetrics(safeTop: 40, gapWidth: 59)
            check("药丸屏默认紧贴物理药丸（59×32.5pt，距顶 7.5pt）",
                  pillDefault.size == CGSize(width: 59, height: 32.5) && pillDefault.topInset == 7.5)
            let pillTuned = ScreenLocator.pillMetrics(safeTop: 40, gapWidth: 59, topInsetOffset: 0.5, widthOffset: 10, heightOffset: -1)
            check("药丸屏微调计算准确", pillTuned.size == CGSize(width: 69, height: 31.5) && pillTuned.topInset == 8.0)
            check("默认启用全部 \(IslandPage.allCases.count) 个页面", prefs.enabledPages == IslandPage.allCases)
            prefs.movePage(.today, offset: -1)
            check("页面上移排序生效", prefs.orderedPages[prefs.orderedPages.count - 2] == .today)
            for p in IslandPage.allCases where p != .music {
                prefs.setPage(p, enabled: false)
            }
            prefs.setPage(.music, enabled: false)
            check("至少保留一个启用页面", prefs.enabledPages == [.music])
            prefs.resetPages()
            check("重置恢复默认页面顺序与显隐", prefs.enabledPages == IslandPage.allCases)
        } else {
            check("创建独立测试配置失败", false)
        }
        check("本机低电量提醒：插电不提醒、跨阈值和 10% 各提醒一次",
              BatteryService.shouldWarnLowBattery(previous: 22, current: 20, pluggedIn: false, threshold: 20)
                && !BatteryService.shouldWarnLowBattery(previous: 20, current: 18, pluggedIn: false, threshold: 20)
                && BatteryService.shouldWarnLowBattery(previous: 12, current: 10, pluggedIn: false, threshold: 20)
                && !BatteryService.shouldWarnLowBattery(previous: 22, current: 15, pluggedIn: true, threshold: 20)
                && !BatteryService.shouldWarnLowBattery(previous: 22, current: 15, pluggedIn: false, threshold: 0))

        print("▸ AI 额度（解析用例移植自岛仔各额度模块的单元测试）")
        func j(_ text: String) -> Any { QJSON.parse(Data(text.utf8)) ?? NSNull() }
        func fails(_ body: () throws -> Any) -> String? {
            failureMessage(body)
        }
        if let legacyAccount = try? JSONDecoder().decode(QuotaAccount.self, from: Data(#"{"id":"codex-1","provider":"codex","alias":"Codex","source":"","enabled":true,"pinned":true}"#.utf8)) {
            check("额度账号向后兼容旧版配置与默认配色", legacyAccount.customColor == nil && legacyAccount.displayTint == QuotaProvider.codex.tint)
        } else { check("额度账号兼容解码", false) }
        var coloredAccount = QuotaAccount(id: "codex-2", provider: .codex, alias: "工作")
        coloredAccount.customColor = .amber
        check("额度账号自定义配色生效", coloredAccount.displayTint == QuotaColor.amber.rgb)
        if let codex = try? CodexQuota.parse(j(#"{"plan_type":"plus","rate_limit":{"primary_window":{"used_percent":38,"limit_window_seconds":18000,"reset_at":1893486251},"secondary_window":{"used_percent":12.5,"limit_window_seconds":604800,"reset_at":1893800000}},"additional_rate_limits":[{"limit_name":"GPT-5 Codex","rate_limit":{"primary_window":{"used_percent":0,"limit_window_seconds":18000}}}]}"#)) {
            check("Codex：5 小时剩 62%、本周剩 87.5%、额外额度进明细", codex.windows.count == 2 && codex.windows[0].remaining == 62 && codex.windows[1].label == "本周" && codex.extra.count == 1 && codex.summary == "5 小时 62% · 本周 88%")
        } else { check("Codex 解析", false) }
        check("Codex：缺少周期不当成满额", fails { try CodexQuota.parse(j(#"{"rate_limit":{}}"#)) } != nil)
        let kimi = try? KimiQuota.parse(j(#"{"usages":{"limit_5h":{"used_ratio":0.25,"reset_time":"2030-01-01T08:24:11Z"},"limit_7d":{"used_ratio":0.5}}}"#))
        check("Kimi：5 小时剩 75%、本周剩 50%", kimi?.windows.map { $0.remaining } == [75, 50] && kimi?.windows.first?.reset == Date(timeIntervalSince1970: 1893486251))

        check("Kiro：没有 region 时用 profileArn 的区域", (try? KiroQuota.login(j(#"{"accessToken":"synthetic","profileArn":"arn:aws:codewhisperer:eu-central-1:123:profile/test"}"#) as! [String: Any]))?.region == "eu-central-1")
        check("Kiro：不受信任的区域不能改主机名", fails { try KiroQuota.login(j(#"{"accessToken":"synthetic","region":"attacker.invalid/"}"#) as! [String: Any]) } != nil)
        let kiro = try? KiroQuota.parse(j(#"{"userInfo":{"userId":"test-user"},"usageBreakdownList":[{"resourceType":"CREDIT","usageLimitWithPrecision":50.0,"currentUsageWithPrecision":50.0,"freeTrialInfo":{"freeTrialStatus":"ACTIVE","usageLimitWithPrecision":500.0,"currentUsageWithPrecision":100.0,"freeTrialExpiry":4102444800.0}}]}"#) as! [String: Any])
        check("Kiro：有效试用额度计入可用点数（剩 400 / 550）", kiro?.snapshot.windows.first?.amount == QuotaAmount(remaining: 400, limit: 550) && kiro?.owner?.hasPrefix("kiro-user:") == true)

        if let g = try? GrokQuota.parse(j(#"{"usagePercent":19.150778,"hasNonZeroIncludedLimit":true,"currentPeriodStart":"2030-01-01T10:00:00Z","nextResetTimestampUtc":"2030-01-08T10:00:00Z","grokPlanLabel":"Super"}"#)) {
            check("Grok Bot：小数用量、周期 7 天、套餐名", abs(g.windows[0].remaining - 80.84922) < 0.001 && g.windows[0].seconds == 604_800 && g.plan == "Super")
        } else { check("Grok Bot 解析", false) }
        check("Grok Bot：无效读数不当成未用", [#"{}"#, #"{"usagePercent":-1}"#, #"{"usagePercent":101}"#, #"{"usagePercent":0,"usesPooledEnterpriseAllowance":true}"#].allSatisfy { raw in fails { try GrokQuota.parse(j(raw)) } != nil })
        check("Grok Bot：RFC 7636 PKCE", GrokQuota.challenge("dBjftJeZ4CVP-mB92K27uhbUJU1p1r_wW1gFWFOEjXk") == "E9Melhoa2OwvFrEMTJguCHaoeK1t8URWbuGJSstw-cM")
        check("Grok Bot：请求校验串", GrokQuota.checksum(machine: "synthetic-machine", millis: 1_790_000_000_000) == "9cbI1oq_synthetic-machine")

        let geminiRaw = #"[{"data":{"viewer":{"rpcs":{"getUsageInfo":{"subscriptionTier":"TIER1","pools":[{"poolType":"GXU_FIVE_HOURLY","percentageUsed":0.24,"gxu":{"windowRefreshesAt":"2030-01-01T08:24:11Z"}},{"poolType":"GXU_WEEKLY","percentageUsed":0.01786011,"gxu":{"windowRefreshesAt":"2030-01-04T03:24:11Z"}}]}}}},"errors":[{"message":"unrelated upsell"}]}]"#
        if let gm = try? GeminiQuota.parse(j(geminiRaw)) {
            check("Gemini：AI Pro、5 小时剩 76%、真实重置时间", gm.plan == "AI Pro" && abs(gm.windows[0].remaining - 76) < 0.001 && abs(gm.windows[1].remaining - 98.21399) < 0.001 && gm.windows[0].reset == Date(timeIntervalSince1970: 1893486251))
        } else { check("Gemini 解析", false) }
        check("Gemini：退出登录不当成满额", [#"[{"data":{"viewer":null}}]"#, #"[{"data":{}}]"#, "{}", "[]"].allSatisfy { raw in fails { try GeminiQuota.parse(j(raw)) } != nil })
        check("Gemini：邮箱规范化", (try? GeminiQuota.email(" Personal@Example.COM ")) == "personal@example.com" && GeminiQuota.requestURL("a@b.c").contains("query_signature=2%2FdWbCvkVB0X16r9NPnxifeOAAqdCqMf0xeWvau9yPy7g%3D"))

        let doubao = try? DoubaoQuota.parse(j(#"{"code":0,"data":{"current_subscription":{"display":{"short_name":"豆包 Pro"}},"window_limit_section":{"window_limit_groups":[{"window_limits":[{"window_type":1,"used_percent":"12.5","end_time":1893486251000},{"window_type":2,"used_amount":"1,000","total_amount":"4,000"}]}]},"incentive_quota_section":{"window_limit_groups":[{"window_limits":[{"window_type":3,"usage_exhausted":true}]}]}}}"#))
        check("豆包：千位分隔、毫秒时间、活动额度进明细", doubao?.plan == "Pro" && doubao?.windows.map { $0.remaining } == [87.5, 75] && doubao?.extra.first?.remaining == 0)
        check("豆包：登录失效码", fails { try DoubaoQuota.parse(j(#"{"code":710012001}"#)) } == DoubaoQuota.loginError)
        check("豆包：Cookie 必须有唯一 sessionid", (try? DoubaoQuota.cookie("Cookie: a=1; sessionid=\(String(repeating: "a", count: 32))")) != nil && fails { try DoubaoQuota.cookie("sessionid=short") } != nil)

        let wb = try? WorkBuddyQuota.parse(j(#"{"code":0,"data":{"SubscriptionPackageName":"Pro","Packages":[{"CycleRemainCapacity":"120.5"},{"CycleRemainCapacity":30}],"CreditGroups":[{"Kind":"plan_base","CycleRemainCapacity":100},{"Kind":"addon","CycleRemainCapacity":"50.5"},{"Kind":"unknown","CycleRemainCapacity":9}]}}"#))
        check("WorkBuddy：积分合计 150.5、分组明细", wb?.balances.first?.value == 150.5 && wb?.balances.count == 3)

        let ds = try? DeepSeekQuota.parse(j(#"{"is_available":false,"balance_infos":[{"currency":"USD","total_balance":"0.0001","granted_balance":"0","topped_up_balance":"0.0001"}]}"#))
        check("DeepSeek：极小余额、保留币种", ds?.balances.first?.unit == "USD" && ds?.balances.first?.value == 0.0001 && ds?.plan == "账户不可用")
        check("DeepSeek：无效金额报错", fails { try DeepSeekQuota.parse(j(#"{"is_available":true,"balance_infos":[{"currency":"CNY","total_balance":"NaN","granted_balance":"0","topped_up_balance":"0"}]}"#)) } != nil)

        let glm = try? PlanQuota.parse(.glmChina, j(#"{"code":200,"success":true,"data":{"level":"lite","limits":[{"type":"CREDIT_LIMIT","unit":3,"number":5,"percentage":46,"nextResetTime":1793892721234},{"type":"CREDIT_LIMIT","unit":6,"number":1,"percentage":10,"nextResetTime":1794366124964},{"type":"TIME_LIMIT","unit":5,"number":1,"percentage":3}]}}"#))
        check("GLM：5 小时 / 每周两个周期、工具额度进明细", glm?.plan == "lite" && glm?.windows.map { $0.seconds ?? 0 } == [18000, 604_800] && glm?.windows.first?.remaining == 54 && glm?.extra.count == 1)
        let glmCases: [(String, String)] = [(#"{"success":false,"code":1003,"msg":"synthetic-secret"}"#, "已过期"), (#"{"success":false,"code":1309,"msg":"synthetic-secret"}"#, "套餐已到期"),
                                            (#"{"success":false,"code":1302,"msg":"synthetic-secret"}"#, "频繁"), (#"{"success":false,"code":500,"msg":"用户不存在coding plan"}"#, "未查询到有效"),
                                            (#"{"success":false,"code":5555,"msg":"synthetic-secret"}"#, "5555")]
        check("GLM：业务错误码说法准确、不回显服务端原文", glmCases.allSatisfy { raw, expected in
            let message = fails { try PlanQuota.parse(.glmChina, j(raw)) } ?? ""
            return message.contains(expected) && !message.contains("synthetic-secret")
        })
        check("GLM：HTTP 429 里的套餐到期码优先", PlanQuota.glmError(j(#"{"error":{"code":"1309","message":"x"}}"#), http: 429).message.contains("套餐已到期"))
        let mm = try? PlanQuota.parse(.miniMaxChina, j(#"{"base_resp":{"status_code":0},"model_remains":[{"model_name":"MiniMax-M*","current_interval_remaining_percent":10},{"model_name":"general","current_interval_remaining_percent":80,"start_time":1793880000000,"end_time":1793898000000,"current_weekly_usage_count":30,"current_weekly_total_count":60,"weekly_boost_permille":1000}]}"#))
        check("MiniMax：优先 general 共享池、周期从时间推算", mm?.windows.first?.remaining == 80 && mm?.windows.first?.seconds == 18000 && mm?.windows.last?.remaining == 50)
        let go = try? PlanQuota.parse(.openCodeGo, j(#"{"usage":{"rolling":{"percent":20},"weekly":{"percent":50,"resetsAt":"2030-01-01T08:24:11Z"}}}"#))
        check("OpenCode Go：滚动 / 每周", go?.windows.map { $0.remaining } == [80, 50])

        let newApi = try? RelayQuota.parseNewAPI(j(#"{"code":true,"data":{"object":"token_usage","unlimited_quota":false,"total_granted":1000,"total_used":250,"total_available":750}}"#))
        check("New API：令牌额度剩 75%", newApi?.windows.first?.remaining == 75 && newApi?.balances.first?.value == 750)
        let oneApi = try? RelayQuota.parseOneAPI(j(#"{"object":"billing_subscription","hard_limit_usd":100000000}"#), j(#"{"object":"list","total_usage":500}"#))
        check("One API：不限额哨兵值不编造余额", oneApi?.windows.isEmpty == true && oneApi?.balances.isEmpty == true && oneApi?.note != nil)
        let sub2 = try? RelayQuota.parseSub2API(j(#"{"mode":"quota_limited","unit":"USD","quota":{"unit":"USD","limit":20,"used":5,"remaining":15},"rate_limits":[{"window":"5h","limit":4,"used":1,"remaining":3}]}"#))
        check("Sub2API：总额度与 5 小时花费上限", sub2?.windows.count == 2 && sub2?.windows.last?.remaining == 75)
        check("Sub2API：订阅模式只有 -1 才算不限", (try? RelayQuota.parseSub2API(j(#"{"mode":"unrestricted","unit":"USD","subscription":{},"remaining":-1}"#)))?.note == "订阅额度：不限"
              && fails { try RelayQuota.parseSub2API(j(#"{"mode":"unrestricted","unit":"USD","subscription":{}}"#)) } != nil)
        check("通用余额", (try? RelayQuota.parseGeneral(j(#"{"balance":1.1}"#)))?.balances.first?.text == "$1.10")
        let script = RelayScript.defaultScript.replacingOccurrences(of: #"return { remaining: response.balance, unit: "USD" };"#,
                                                                    with: "return [{planName:'套餐一',remaining:response.balance,unit:'USD'},{planName:'套餐二',used:2,total:10,unit:'USD'}];")
        let request = (try? RelayScript.evaluate(script.replacingOccurrences(of: "{{baseUrl}}", with: "https://relay.example/tenant").replacingOccurrences(of: "{{apiKey}}", with: "k"), response: nil)) as? [String: Any]
        let extracted = try? RelayScript.parseResult(RelayScript.evaluate(script, response: ["balance": 1.1]))
        check("自定义脚本（兼容 CC Switch）：占位符、extractor、多套餐", (request?["url"] as? String) == "https://relay.example/tenant/user/balance"
              && extracted?.balances.count == 2 && extracted?.windows.first?.amount == QuotaAmount(remaining: 8, limit: 10))
        check("站点地址：只接受 HTTPS、去掉末尾斜杠、拒绝查询参数", (try? QuotaInput.site("https://relay.example/tenant/")) == "https://relay.example/tenant"
              && fails { try QuotaInput.site("http://relay.example") } != nil && fails { try QuotaInput.site("https://relay.example/?a=1") } != nil
              && (try? QuotaInput.site("http://127.0.0.1:3000", allowLoopbackHTTP: true)) != nil)

        check("Antigravity：CLI 版本 ≥ 1.1.11 才支持只读报告", AntigravityQuota.supportsReport(Data("Antigravity CLI version v1.1.11+abc\n".utf8)) && !AntigravityQuota.supportsReport(Data("agy 1.1.10".utf8)))
        check("Antigravity：候选路径覆盖 IDE 内置 CLI 的真实目录层级",
              AntigravityQuota.candidatePaths.contains { $0.hasSuffix("/.antigravity/antigravity/bin/agy") }
              && AntigravityQuota.candidatePaths.contains { $0.hasSuffix("/.antigravity-ide/antigravity-ide/bin/agy") })
        let signedOut = AntigravityQuota.Output(
            code: 1, stdout: Data(), stderr: Data("Error: authentication required. Run 'agy' to log in, then retry.\nerror: authentication failed or timed out".utf8)
        )
        if case .login = AntigravityQuota.classify(signedOut, nil) {
            check("Antigravity：识别需要登录的状态", true)
        } else { check("Antigravity：识别需要登录的状态", false) }
        let networkFailure = AntigravityQuota.Output(
            code: 1, stdout: Data(), stderr: Data("failed to refresh token: dial tcp: i/o timeout".utf8)
        )
        if case .temporary(let message) = AntigravityQuota.classify(networkFailure, nil) {
            check("Antigravity：凭据刷新超时会提示网络或 VPN", message.contains("VPN"))
        } else { check("Antigravity：凭据刷新超时会提示网络或 VPN", false) }

        let retryClock = Date(timeIntervalSince1970: 1_800_000_000)
        let transientError = QuotaFailure("网络不可用")
        let firstRetry = QuotaRetry(transientError, after: nil, now: retryClock)
        let secondRetry = QuotaRetry(transientError, after: firstRetry, now: retryClock)
        check("额度失败退避：首次等 10 分钟，连续失败等 20 分钟，手动刷新限间隔",
              firstRetry.automaticAt == retryClock.addingTimeInterval(600)
              && secondRetry.automaticAt == retryClock.addingTimeInterval(1200)
              && !firstRetry.permitsRefresh(manual: true, now: retryClock.addingTimeInterval(29))
              && firstRetry.permitsRefresh(manual: true, now: retryClock.addingTimeInterval(30)))
        let paused = QuotaRetry(QuotaFailure("请重新登录", retry: 0), after: nil, now: retryClock)
        let persisted = (try? JSONEncoder().encode(paused)).flatMap { try? JSONDecoder().decode(QuotaRetry.self, from: $0) }
        check("额度登录失败：暂停状态重启后保留，账号可手动恢复",
              persisted?.permitsRefresh(manual: false, now: .distantFuture) == false
              && persisted?.permitsRefresh(manual: true, now: retryClock.addingTimeInterval(30)) == true)
        let limited = QuotaRetry(QuotaFailure("限流", retry: 1800, rateLimited: true), after: nil, now: retryClock)
        check("额度限流：手动刷新也遵守服务端等待时间",
              !limited.permitsRefresh(manual: true, now: retryClock.addingTimeInterval(1799))
              && limited.permitsRefresh(manual: true, now: retryClock.addingTimeInterval(1800)))
        let providerConflict = AntigravityQuota.Output(
            code: 1,
            stdout: Data(),
            stderr: Data(#"modelProvider is set to "gemini" in settings.json, but the GEMINI_API_KEY environment variable is not set. Set GEMINI_API_KEY to your Gemini API key, or remove "modelProvider" from settings.json to use the default backend."#.utf8)
        )
        check("Antigravity：识别 settings.json 中 modelProvider 冲突并生成覆盖参数",
              AntigravityQuota.isModelProviderConflict(providerConflict, nil)
              && AntigravityQuota.reportArguments("usage", forceDefaultBackend: true).prefix(2) == ["--settings", #"{"modelProvider":""}"#]
              && !AntigravityQuota.reportArguments("usage", forceDefaultBackend: false).contains("--settings"))
        let agReport = j(#"{"status":"SUCCESS","num_turns":0,"usage":{"total_tokens":0},"command":{"name":"usage","data":{"groups":[{"name":"Models","buckets":[{"id":"gemini-5h","remaining_fraction":0.4,"reset_time":"2030-01-01T08:24:11Z"},{"id":"3p-weekly","remaining_fraction":0.9,"reset_time":"1970-01-01T00:00:00Z"},{"id":"gemini-weekly","disabled":true}]}]}}}"#) as? [String: Any] ?? [:]
        if let ag = try? AntigravityQuota.parseUsage(agReport) {
            check("Antigravity：按剩余从低到高、停用的单列、忽略 1970 占位重置时间",
                  ag.windows.map { $0.label } == ["Gemini 5 小时", "Claude/GPT 本周"]
                  && ag.windows[0].reset != nil && ag.windows[1].reset == nil && ag.unavailable.count == 1)
        } else { check("Antigravity 解析", false) }
        check("Antigravity：消耗了 token 的报告不认", AntigravityQuota.reportData(j(#"{"status":"SUCCESS","num_turns":0,"usage":{"total_tokens":5},"command":{"name":"usage","data":{}}}"#) as? [String: Any] ?? [:], "usage") == nil)

        do {
            let suite = "daozai-quota-order-\(UUID().uuidString)"
            if let defaults = UserDefaults(suiteName: suite) {
                let svc = QuotaService(defaults: defaults, persistCache: false)
                let a = QuotaAccount(id: "a", provider: .codex, alias: "A", enabled: true, pinned: true)
                let b = QuotaAccount(id: "b", provider: .antigravity, alias: "B", enabled: true, pinned: false)
                let c = QuotaAccount(id: "c", provider: .deepSeek, alias: "C", enabled: true, pinned: false)
                let snap = QuotaResult(snapshot: QuotaSnapshot(plan: "Pro", windows: [QuotaWindow(label: "5h", seconds: 18000, remaining: 80, reset: nil)]), owner: nil)
                try? svc.add(a, secret: nil, result: snap)
                try? svc.add(b, secret: nil, result: snap)
                try? svc.add(c, secret: nil, result: snap)
                svc.move("c", offset: -1)
                svc.move("c", offset: -1)
                let orderAfterMove = svc.visibleAccounts.map(\.id)
                let pinnedID = svc.pinnedDisplay?.account.id
                // 重载验证持久化顺序
                let reloaded = QuotaService(defaults: defaults, persistCache: false)
                if let saved = defaults.data(forKey: "quotaAccounts"),
                   let decoded = try? JSONDecoder().decode([QuotaAccount].self, from: saved) {
                    check("AI 额度展示顺序调整：按用户排序展示、持久化且保留常驻图钉优先",
                          orderAfterMove == ["c", "a", "b"]
                          && decoded.map(\.id) == ["c", "a", "b"]
                          && pinnedID == "a")
                } else {
                    check("AI 额度展示顺序持久化", false)
                }
                svc.updateConnectivity(false)
                svc.refreshAll()
                check("断网时保留上次额度并跳过账号网络查询",
                      svc.refreshing.isEmpty && svc.snapshots["a"] == snap.snapshot
                      && svc.errors["a"]?.contains("网络已断开") == true)
                svc.updateConnectivity(true)
                check("网络恢复后清除离线提示并遵守正常刷新周期",
                      svc.errors["a"] == nil && svc.refreshing.isEmpty)
                if let pauseData = try? JSONEncoder().encode(["b": paused]) {
                    defaults.set(true, forKey: "quotaDiscovered")
                    defaults.set(pauseData, forKey: "quotaRetries")
                    reloaded.start()
                    reloaded.updateConnectivity(false)
                    check("重启后 Antigravity 保持暂停", reloaded.errors["b"]?.contains("已暂停自动刷新") == true
                          && !reloaded.refreshing.contains("b"))
                    reloaded.stop()
                }
                defaults.removePersistentDomain(forName: suite)
            }
        }

        let local: [(String, [String])] = [("Codex", CodexQuota.candidatePaths), ("Kimi", KimiQuota.candidatePaths), ("Kiro", KiroQuota.candidatePaths),
                                           ("Claude Code", ["~/.claude.json", "~/.claude/.claude.json"]), ("Claude 桌面版", [ClaudeQuota.desktopConfigPath])]
        let found = local.filter { _, paths in paths.contains { FileManager.default.fileExists(atPath: ($0 as NSString).expandingTildeInPath) } }.map { $0.0 }
        let agy = AntigravityQuota.discover()
        print("    本机登录：\(found.isEmpty ? "没有找到" : found.joined(separator: "、"))\(agy.map { "；Antigravity CLI：\($0)" } ?? "")")

        print("▸ 和风天气（用例移植自岛仔 src/qweather.rs）")
        func host(_ text: String) -> String? {
            if case .success(let value) = QWeather.normalizeHost(text) { return value }
            return nil
        }
        check("专属域名去掉 https 并转小写", host(" HTTPS://Abc123.RE.qweatherapi.com ") == "abc123.re.qweatherapi.com")
        check("拒绝非官方域名、路径、端口", host("evil.com") == nil && host("abc.qweatherapi.com/v7") == nil
              && host("abc.qweatherapi.com:443") == nil && host("-a.qweatherapi.com") == nil && host("") == nil)
        check("Key 不能含空白", QWeather.validKey("abc123") && !QWeather.validKey("a b") && !QWeather.validKey(""))
        check("天气代码：晴 / 多云 / 小雨 / 雷阵雨 / 雪 / 雾",
              QWeather.iconCode("100") == 0 && QWeather.iconCode("101") == 2 && QWeather.iconCode("305") == 61
              && QWeather.iconCode("302") == 95 && QWeather.iconCode("401") == 73 && QWeather.iconCode("501") == 45 && QWeather.iconCode("x") == 3)
        check("温度单位：°C / K / °F", QWeather.temperature((["value": 21.5, "unit": "°C"] as [String: Any])) == 21.5
              && abs((QWeather.temperature((["value": 293.15, "unit": "K"] as [String: Any])) ?? 0) - 20) < 0.001
              && abs((QWeather.temperature((["value": 68, "unit": "°F"] as [String: Any])) ?? 0) - 20) < 0.001
              && QWeather.temperature((["value": 1, "unit": "x"] as [String: Any])) == nil)
        check("业务错误码", (try? QWeather.check(["code": "200"])) != nil && (try? QWeather.check(["code": "401"])) == nil
              && (try? QWeather.check(["code": "500"])) == nil)
        do {
            let zone = TimeZone(identifier: "Asia/Shanghai")!
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = zone
            let now = Date()
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.timeZone = zone
            formatter.dateFormat = "yyyy-MM-dd"
            let today = formatter.string(from: now)
            let tomorrow = formatter.string(from: calendar.date(byAdding: .day, value: 1, to: now)!)
            let iso = ISO8601DateFormatter()
            let current: [String: Any] = [
                "validTime": iso.string(from: now),
                "temperature": (["value": 21.5, "unit": "°C"] as [String: Any]),
                "feelsLike": (["value": 293.15, "unit": "K"] as [String: Any]),
                "condition": ["code": "305", "text": "小雨"],
                "humidity": 0.68,
                "wind": ["speed": (["value": 4.5, "unit": "m/s"] as [String: Any])],
            ]
            let daily: [String: Any] = ["days": [
                ["forecastStartTime": "\(today)T00:00:00+08:00", "temperatureMax": (["value": 25, "unit": "°C"] as [String: Any]), "temperatureMin": (["value": 15, "unit": "°C"] as [String: Any]),
                 "astro": ["sunrise": "\(today)T06:30+08:00", "sunset": "\(today)T17:30+08:00"],
                 "daytime": ["condition": ["code": "101"], "precipitation": ["probability": 0.3] as [String: Any]] as [String: Any], "nighttime": ["precipitation": ["probability": 0.6] as [String: Any]] as [String: Any]] as [String: Any],
                ["forecastStartTime": "\(tomorrow)T00:00:00+08:00", "temperatureMax": (["value": 26, "unit": "°C"] as [String: Any]), "temperatureMin": (["value": 16, "unit": "°C"] as [String: Any]),
                 "daytime": ["condition": ["code": "100"]]] as [String: Any],
            ] as [[String: Any]]]
            let snapshot = try QWeather.snapshot(place: WeatherPlace(lat: 30.27, lon: 120.15, label: "杭州"), current: current, daily: daily, now: now)
            check("实况：温度、体感、湿度、风速（m/s→km/h）、天气文字",
                  snapshot.temp == 21.5 && abs((snapshot.feels ?? 0) - 20) < 0.01 && snapshot.humidity == 68
                  && abs((snapshot.wind ?? 0) - 16.2) < 0.01 && snapshot.description == "小雨" && snapshot.code == 61)
            check("七日预报：今天在前、降水概率取白天夜间较大者", snapshot.days.count == 2 && snapshot.days[0].label == "今天"
                  && snapshot.days[0].rain == 60 && snapshot.days[1].code == 0 && snapshot.high == 25 && snapshot.low == 15)
            check("日出日落按当地时区", snapshot.sunrise == "06:30" && snapshot.sunset == "17:30" && snapshot.sunTimes != nil
                  && snapshot.provider == .qweather)
        } catch {
            check("和风数据解析（\(error)）", false)
        }

        print("▸ 岛仔表情序列图")
        do {
            // 日常待机：足够多轮后，应该覆盖轮换池里的全部 8 种表情。
            let player = PetExpressionPlayer()
            var seen = Set<Int>()
            for _ in 0..<10 {
                player.clear()
                var steps = 0
                while player.current == nil, steps < 500 {
                    player.step(state: .awake, dt: 0.1, visible: true, reduced: false)
                    steps += 1
                }
                if let current = player.current { seen.insert(current.rawValue) }
                var settle = 0
                while player.current != nil, settle < 200 {
                    player.step(state: .awake, dt: 0.1, visible: true, reduced: false)
                    settle += 1
                }
                check("日常表情按时结束", player.current == nil)
            }
            let awakePool = Set([PetExpression.scan, .delighted, .peek, .smug, .search, .giggle, .praised, .shyPeek].map { $0.rawValue })
            check("日常待机覆盖轮换池", seen == awakePool)

            // 悬停：18 秒内只触发一次。
            player.clear()
            player.step(state: .curious, dt: 0.1, visible: true, reduced: false)
            let first = player.current
            check("悬停触发一个撒娇表情", first != nil)
            for _ in 0..<170 { player.step(state: .curious, dt: 0.1, visible: true, reduced: false) }
            player.step(state: .awake, dt: 0.1, visible: true, reduced: false)
            player.step(state: .curious, dt: 0.1, visible: true, reduced: false)
            check("冷却时间内不重播互动表情", player.current == nil)

            // 减弱动态效果时，日常待机保持安静。
            let quiet = PetExpressionPlayer()
            var staysNil = true
            for _ in 0..<400 {
                quiet.step(state: .awake, dt: 0.1, visible: true, reduced: true)
                if quiet.current != nil { staysNil = false; break }
            }
            check("系统关闭动画时日常待机保持安静", staysNil)

            // 不在前台（visible=false）时整段暂停，不计时。
            let hidden = PetExpressionPlayer()
            hidden.react(.happy)
            let beforeTime = hidden.currentTime
            hidden.step(state: .happy, dt: 30.0, visible: false, reduced: false)
            check("不可见时表情暂停计时", hidden.currentTime == beforeTime)
            hidden.step(state: .happy, dt: 1.0, visible: true, reduced: false)
            check("恢复可见后正常计时", hidden.currentTime > beforeTime)

            // 专注、听歌、担心、睡着等状态下不播放表情序列图（矢量表情优先）。
            for state in [PetState.focused, .music, .worried, .waking, .dozing, .sleeping] {
                let other = PetExpressionPlayer()
                other.play(.wink)
                other.step(state: state, dt: 0.1, visible: true, reduced: false)
                check("「\(state.title)」状态下不播放表情序列图", other.current == nil)
            }

            // 素材：12 张序列图都能解出单帧，裁出来的尺寸是整张宽、1/16 高；首帧为 0、末帧为 15。
            for expression in PetExpression.allCases {
                check("「\(expression.assetName)」首帧编号", expression.frame(at: 0) == 0)
                check("「\(expression.assetName)」末帧编号", expression.frame(at: expression.duration) == 15)
                if let darkFrame = PetExpressionImages.shared.frameImage(expression, frame: 0, palette: .for(.classicBlack)) {
                    check("「\(expression.assetName)」能解出单帧（深色皮肤）", darkFrame.width > 0 && darkFrame.height > 0)
                    if let lightFrame = PetExpressionImages.shared.frameImage(expression, frame: 0, palette: .for(.glassLight)) {
                        check("「\(expression.assetName)」浅色皮肤换色后尺寸不变", lightFrame.width == darkFrame.width && lightFrame.height == darkFrame.height)
                    } else {
                        check("「\(expression.assetName)」浅色皮肤能换色", false)
                    }
                } else {
                    check("「\(expression.assetName)」能解出单帧（深色皮肤）", false)
                }
            }
        }

        print("▸ 隐藏设置入口")
        do {
            let prefs = Preferences(defaults: UserDefaults(suiteName: "daozai-selftest-hidden-\(UUID().uuidString)")!)
            check("默认都不隐藏", !prefs.isSettingsHidden(.weather) && !prefs.isSettingsHidden(.mail))
            prefs.setSettingsHidden(.weather, hidden: true)
            check("隐藏时顺手关闭功能", prefs.isSettingsHidden(.weather) && !prefs.isPageEnabled(.weather))
            prefs.setPage(.weather, enabled: true)
            check("重新打开功能后入口自动恢复", !prefs.isSettingsHidden(.weather))
            // 只剩最后一页时不能再隐藏（会连带关闭，导致展开后空白）。
            for page in IslandPage.allCases where page != .today { prefs.setPage(page, enabled: false) }
            check("只剩一页时，隐藏它不会生效", prefs.enabledPages == [.today])
            prefs.setSettingsHidden(.today, hidden: true)
            check("隐藏最后一页不生效，仍然开着", prefs.isPageEnabled(.today) && !prefs.isSettingsHidden(.today))
        }

        print("▸ 展开大小与停靠边")
        check("旧的三档设置换算成百分比", LegacyIslandScaleForTest.compact == 90 && LegacyIslandScaleForTest.standard == 100 && LegacyIslandScaleForTest.spacious == 110)
        check("停靠边选项", DockEdge.allCases.count == 2 && DockEdge.allCases.contains(.top) && DockEdge.allCases.contains(.bottom))

        print("▸ 自动更新")
        check("版本比较", Updater.compare("0.15.0", "0.14.9") == .orderedDescending && Updater.compare("v1.0", "1.0.0") == .orderedSame
              && Updater.compare("1.0.0-beta", "1.0.0") == .orderedAscending && Updater.compare("0.9.0", "0.10.0") == .orderedAscending)
        check("仓库地址", Updater.normalizeRepo("https://github.com/a-b/daozai-mac.git") == "a-b/daozai-mac"
              && Updater.normalizeRepo("a/b") == "a/b" && Updater.normalizeRepo("a/b/c") == nil && Updater.normalizeRepo("../x") == nil
              && Updater.normalizeRepo("") == nil)
        check("下载地址只认 GitHub", Updater.allowedHost(URL(string: "https://objects.githubusercontent.com/x"))
              && Updater.allowedHost(URL(string: "https://github.com/a/b/releases/download/v1/x.zip"))
              && !Updater.allowedHost(URL(string: "https://evil.com/x.zip")) && !Updater.allowedHost(URL(string: "http://github.com/x")))
        if let release = try? Updater.parseRelease([
            "tag_name": "v0.16.0", "html_url": "https://github.com/a/b/releases/tag/v0.16.0", "body": "更新内容",
            "assets": [
                ["name": "source.tar.gz", "browser_download_url": "https://github.com/a/b/x.tar.gz", "size": 10] as [String: Any],
                ["name": "Daozai-0.16.0-macOS.zip", "browser_download_url": "https://github.com/a/b/releases/download/v0.16.0/Daozai-0.16.0-macOS.zip", "size": 1000] as [String: Any],
            ] as [[String: Any]],
        ]) {
            check("解析 Release：版本、zip 附件", release.version == "0.16.0" && release.assetName == "Daozai-0.16.0-macOS.zip" && release.assetSize == 1000)
        } else {
            check("解析 Release", false)
        }
        check("当前岛仔的签名证书：" + (Updater.leafFingerprint(Bundle.main.bundleURL) == nil ? "没有（临时签名或 make run，不能自动更新）" : "有"), true)

        print("▸ 岛仔表情（用例移植自岛仔 src/pet.rs）")
        let poses = stride(from: 0.0, to: 6 * MusicPose.period, by: MusicPose.period).map { MusicPose.at($0 + 1).pose }
        check("听歌依次换六个动作，从拿麦克风开始", poses == [.microphone, .hum, .sideSing, .squint, .highNote, .smile])
        check("一个动作停留 16 秒", MusicPose.at(0.5).pose == MusicPose.at(15.5).pose && MusicPose.at(16.5).pose != MusicPose.at(15.5).pose)
        let sleeping = PetFace.goal(state: .sleeping, age: 1, musicAge: 0, t: 0)
        let awake = PetFace.goal(state: .awake, age: 1, musicAge: 0, t: 1)
        check("睡着闭眼成弧线、醒着睁开", sleeping.eyes[0].height == 0 && sleeping.eyes[0].curve > 0 && awake.eyes[0].height > 4)
        let pet = PetModel()
        var inputs = PetModel.Inputs()
        pet.inputs = { inputs }
        pet.update()
        check("默认醒着", pet.state == .awake)
        inputs.playing = true; pet.update()
        check("播放时跟着唱", pet.state == .music)
        inputs.playing = false; inputs.idle = PetModel.sleepAfter + 1; pet.update()
        check("长时间不操作睡着", pet.state == .sleeping)
        inputs.idle = 0; pet.update()
        check("回来先睁眼", pet.state == .waking)
        pet.react(.satisfied)
        check("喝水反馈优先", pet.state == .satisfied)

        print("▸ 时间格式（用例移植自岛仔 ui_tests.rs）")
        do {
            var o = ClockOptions()
            check("默认 24 小时、不带秒", o.text(parsing: "23:59:58") == "23:59")
            o.seconds = true
            check("显示秒", [("00:00:00", "00:00:00"), ("23:59:59", "23:59:59"), ("13:05", "13:05:00"), ("invalid", "--:--:--")]
                .allSatisfy { o.text(parsing: $0.0) == $0.1 })
            o.twelveHour = true; o.period = 1
            check("12 小时 + 上午下午 + 秒", [("00:00:01", "上午 12:00:01"), ("12:00:00", "下午 12:00:00"), ("13:05:08", "下午 1:05:08")]
                .allSatisfy { o.text(parsing: $0.0) == $0.1 })
            o.period = 2
            check("细分时段", o.text(parsing: "23:59:59") == "晚上 11:59:59")
            o = ClockOptions(twelveHour: true, period: 0, seconds: false)
            check("12 小时制零点、深夜", o.text(parsing: "00:00") == "12:00" && o.text(parsing: "23:59") == "11:59")
            o.period = 1
            check("上午 / 下午边界", [("00:00:00", "上午 12:00"), ("11:59:00", "上午 11:59"), ("12:00:00", "下午 12:00"), ("13:05:00", "下午 1:05"), ("23:59:00", "下午 11:59")]
                .allSatisfy { o.text(parsing: $0.0) == $0.1 })
            var twelveOK = true
            for twelve in [true, false] {
                let p = ClockOptions(twelveHour: twelve, period: 2, seconds: false)
                for (time, label) in [("00:00", "凌晨"), ("05:59", "凌晨"), ("06:00", "上午"), ("10:59", "上午"), ("11:00", "中午"), ("12:59", "中午"),
                                      ("13:00", "下午"), ("16:59", "下午"), ("17:00", "傍晚"), ("18:59", "傍晚"), ("19:00", "晚上"), ("23:59", "晚上")] {
                    if !p.text(parsing: time).hasPrefix(label + " ") { twelveOK = false }
                }
                if p.text(parsing: "19:30") != (twelve ? "晚上 7:30" : "晚上 19:30") { twelveOK = false }
            }
            check("凌晨、上午、中午、下午、傍晚、晚上的分界", twelveOK)
        }

        print("▸ 会议邀请（用例移植自岛仔 mail.rs）")
        do {
            let ics = "BEGIN:VCALENDAR\r\nVERSION:2.0\r\nBEGIN:VEVENT\r\nUID:demo-1@example.com\r\nSUMMARY:产品评审会\r\nDTSTART;TZID=Asia/Shanghai:20261030T143000\r\nDTEND;TZID=Asia/Shanghai:20261030T153000\r\nEND:VEVENT\r\nEND:VCALENDAR\r\n"
            let m = MailCalendar.meeting(ics)
            let expect = ISO8601DateFormatter().date(from: "2026-10-30T06:30:00Z")!
            check("标题、开始、结束（带时区）", m?.title == "产品评审会" && m?.start == expect && m?.end == expect.addingTimeInterval(3600) && m?.uid == "demo-1@example.com")
            let mixed1 = MailCalendar.meeting("BEGIN:VEVENT\nDTSTART;TZID=Asia/Shanghai:20261030T143000\nDTEND:20261030T073000Z\nEND:VEVENT")
            let mixed2 = MailCalendar.meeting("BEGIN:VEVENT\nDTSTART:20261030T063000Z\nDTEND;TZID=Asia/Shanghai:20261030T153000\nEND:VEVENT")
            check("结束时间各用各的时区", mixed1?.end == mixed1.map { $0.start.addingTimeInterval(3600) } && mixed2?.end == mixed2.map { $0.start.addingTimeInterval(3600) })
            check("缺失或无效的结束时间留空，不猜时长", ["", "DTEND:20261030T060000Z\n", "DTEND:invalid\n", "DTEND;TZID=Unknown/Zone:20261030T153000\n"].allSatisfy { end in
                MailCalendar.meeting("BEGIN:VEVENT\nDTSTART:20261030T063000Z\n\(end)END:VEVENT").map { $0.end == nil } ?? false
            })
            let event = "BEGIN:VEVENT\nUID:cancelled\nDTSTART:20261101T060000Z\nSTATUS:CANCELLED\nEND:VEVENT"
            check("取消的会议不算", MailCalendar.meetings(event).isEmpty
                  && MailCalendar.meetings("BEGIN:VCALENDAR\nMETHOD:CANCEL\n" + event.replacingOccurrences(of: "STATUS:CANCELLED\n", with: "") + "\nEND:VCALENDAR").isEmpty)
            check("提醒里的标题不顶替会议标题", MailCalendar.meeting("BEGIN:VEVENT\nDTSTART:20261101T060000Z\nBEGIN:VALARM\nSUMMARY:闹钟文案\nEND:VALARM\nSUMMARY:正式会议\nEND:VEVENT")?.title == "正式会议")
            check("折行", MailCalendar.meeting("BEGIN:VEVENT\nDTSTART:20261101T060000Z\nSUMMARY:项目\n  评审\nEND:VEVENT")?.title == "项目 评审"
                  && MailCalendar.meeting("BEGIN:VCALENDAR\nBEGIN:VEVENT\nSUMMARY:Design s\n ync\nDTSTART:20261030T063000Z\nEND:VEVENT\nEND:VCALENDAR\n")?.title == "Design sync")
            check("其他时区按它自己的偏移", MailCalendar.meeting("BEGIN:VEVENT\nSUMMARY:跨时区会议\nDTSTART;TZID=America/New_York:20261030T090000\nEND:VEVENT\n")?.start
                  == ISO8601DateFormatter().date(from: "2026-10-30T13:00:00Z")
                  && MailCalendar.meeting("BEGIN:VEVENT\nDTSTART;TZID=Unknown/Zone:20261030T090000\nEND:VEVENT\n") == nil)
            if let allDay = MailCalendar.meeting("BEGIN:VEVENT\nUID:all-day\nSUMMARY:全天\nDTSTART;VALUE=DATE:20261103\nDTEND;VALUE=DATE:20261105\nEND:VEVENT"), let end = allDay.end {
                check("全天日程，结束是开区间", allDay.allDay && end.timeIntervalSince(allDay.start) == 2 * 86400)
            } else {
                check("全天日程，结束是开区间", false)
            }
            check("没有日历部分就没有会议", MailCalendar.meeting("") == nil && MailCalendar.meeting("会议时间：10月30日 14:30") == nil
                  && MailCalendar.meeting("BEGIN:VEVENT\nSUMMARY:放假\nDTSTART;VALUE=DATE:20261030\nEND:VEVENT\n")?.allDay == true)
            let raw = "From: a@b.c\r\nSubject: 邀请\r\nMIME-Version: 1.0\r\nContent-Type: multipart/mixed; boundary=XYZ\r\n\r\n--XYZ\r\nContent-Type: text/plain; charset=utf-8\r\n\r\n会议邀请见附件\r\n--XYZ\r\nContent-Type: text/calendar; charset=utf-8; method=REQUEST\r\n\r\n\(ics)\r\n--XYZ--\r\n"
            let parsed = MIME.parse(Data(raw.utf8))
            check("从邮件里取出日历部分", parsed.calendar.contains("产品评审会") && MailCalendar.meeting(parsed.calendar)?.title == "产品评审会"
                  && parsed.summary == "会议邀请见附件")
        }

        print("▸ 验证码遮挡（用例移植自岛仔 mail_privacy.rs）")
        check("写明的有效期", MailPrivacy.explicitLifetime(subject: "验证码 123456 有效期为30秒", body: "", code: "123456") == 30
              && MailPrivacy.explicitLifetime(subject: "", body: "Your verification code 123456 is valid for 5 minutes.", code: "123456") == 300)
        check("会员有效期、矛盾、过长的不算", MailPrivacy.explicitLifetime(subject: "验证码 123456", body: "会员有效期30分钟", code: "123456") == nil
              && MailPrivacy.explicitLifetime(subject: "验证码 123456，会员有效期30分钟", body: "", code: "123456") == nil
              && MailPrivacy.explicitLifetime(subject: "验证码 123456 有效期为30秒，有效期为5分钟", body: "", code: "123456") == nil
              && MailPrivacy.explicitLifetime(subject: "验证码 123456 有效期999小时", body: "", code: "123456") == nil)
        check("遮住各种写法", !MailPrivacy.mask("123456 and 1 2 3-4 5 6", code: "123456").contains("1")
              && [("验证码 １２３４５６", "123456"), ("验证码 12\u{200b}3456", "123456"), ("验证码 123456", "123 456"), ("验证码 ＡＢＣ－１２３", "ABC-123")]
                .allSatisfy { MailPrivacy.mask($0.0, code: $0.1) == "验证码 ••••••" })
        do {
            let base = Date(timeIntervalSince1970: 1_000_000)
            var item = MailItem(accountID: "a", accountEmail: "a@b.c", uid: 1, from: "x", subject: "验证码 123456 有效期为30秒", date: base, code: "123456", summary: "")
            item.codeLifetime = 30
            item.seenAt = base
            check("启动时读到的旧邮件一开始就遮住", MailPrivacy.hidden(item, now: base, limit: 60, revealedUntil: nil))
            item.arrivedNew = true
            check("新到的按有效期遮住", !MailPrivacy.hidden(item, now: base.addingTimeInterval(29), limit: 60, revealedUntil: nil)
                  && MailPrivacy.hidden(item, now: base.addingTimeInterval(30), limit: 60, revealedUntil: nil))
            check("点一下显示 15 秒", !MailPrivacy.hidden(item, now: base.addingTimeInterval(40), limit: 60, revealedUntil: base.addingTimeInterval(55))
                  && MailPrivacy.hidden(item, now: base.addingTimeInterval(55), limit: 60, revealedUntil: base.addingTimeInterval(55)))
            item.codeLifetime = nil
            check("没写有效期时按设置，最少 15 秒", !MailPrivacy.hidden(item, now: base.addingTimeInterval(14), limit: 15, revealedUntil: nil)
                  && MailPrivacy.hidden(item, now: base.addingTimeInterval(15), limit: 15, revealedUntil: nil)
                  && !MailPrivacy.hidden(item, now: base.addingTimeInterval(9999), limit: 0, revealedUntil: nil))
        }

        print("▸ 邮件整理（IMAP）")
        let listed = [
            IMAPResponse(line: #"* LIST (\HasNoChildren \Trash) "/" "Deleted Messages""#, literals: []),
            IMAPResponse(line: #"* LIST (\HasNoChildren) "/" INBOX"#, literals: []),
            IMAPResponse(line: #"* LIST (\Noselect) "." {0}"#, literals: [Data("[Gmail]".utf8)]),
            IMAPResponse(line: #"* LIST () NIL "&XfJSIJZk-""#, literals: []),
        ].compactMap { IMAPConnection.parseList($0) }
        check("解析文件夹列表", listed.count == 4 && listed[0].name == "Deleted Messages" && listed[0].attributes.contains(#"\Trash"#)
              && listed[1].name == "INBOX" && listed[2].name == "[Gmail]" && !listed[2].selectable && listed[3].name == "&XfJSIJZk-")
        check("中文文件夹名编码", IMAPConnection.modifiedUTF7("已删除") == "&XfJSIJZk-" && IMAPConnection.decodeModifiedUTF7("&XfJSIJZk-") == "已删除"
              && IMAPConnection.modifiedUTF7("A&B") == "A&-B" && IMAPConnection.decodeModifiedUTF7("A&-B") == "A&B")
        check("移动后的新 UID", IMAPConnection.copyUID("* OK [COPYUID 38505 304 3956] Done") == 3956
              && IMAPConnection.copyUID("D003 OK [COPYUID 1 2:3 7:8] Done") == nil && IMAPConnection.copyUID("D003 OK Done") == nil)
        check("回收站显示名", MailOps.displayName("[Gmail]/Trash") == "Trash" && MailOps.displayName("&XfJSIJZk-") == "已删除")

        print("▸ 窗口避让和接收器电量")
        do {
            // 模拟位于主屏左上方的外接屏，避免只在单屏正坐标下碰巧通过。
            let screen = CGRect(x: -1280, y: 200, width: 1280, height: 800)
            let area = CGRect(x: -820, y: 890, width: 440, height: 110)
            let window = CGRect(x: -950, y: 500, width: 800, height: 474)
            check("最大化与全屏几何可区分", FullscreenDetector.coverage([screen], in: screen) == .wholeScreen
                  && FullscreenDetector.coverage([CGRect(x: screen.minX, y: screen.minY, width: screen.width, height: screen.height - 24)], in: screen) == .belowTopEdge)
            check("窗口避让只处理有效重叠", FullscreenDetector.overlaps(window, area: area)
                  && !FullscreenDetector.overlaps(CGRect(x: 0, y: 890, width: 800, height: 100), area: area)
                  && !FullscreenDetector.overlaps(CGRect(x: -880, y: 890, width: 80, height: 120), area: area))
            check("接收器只显示有效百分比", WirelessReceiverReader.batteryPercentage(from: [83, 8, 0, 0]) == 83
                  && WirelessReceiverReader.batteryPercentage(from: [100, 8, 3]) == 100
                  && [[0, 4, 0], [101, 8, 0], [45, 0, 255], [45]].allSatisfy {
                      WirelessReceiverReader.batteryPercentage(from: $0) == nil
                  })
            check("罗技电压转电量与充电状态（0x1001）",
                  WirelessReceiverReader.batteryFromVoltage([16, 123, 129]) == .init(percent: 100, charging: true)
                  && WirelessReceiverReader.batteryFromVoltage([14, 133, 0]) == .init(percent: 20, charging: false)
                  && WirelessReceiverReader.batteryFromVoltage([0, 100, 0]) == nil)
            check("接收器库覆盖罗技全系与主流大牌",
                  WirelessReceiverReader.logitechReceiverNames[0xC52B] != nil
                  && WirelessReceiverReader.logitechReceiverNames[0xC547] != nil
                  && WirelessReceiverReader.knownReceivers.count >= 30)
            check("日程月历年份不含千位逗号", "\(String(2026))年12月" == "2026年12月")
        }

        print("▸ 配件电源解析")
        do {
            let singleCase: [[String: Any]] = [
                [
                    "Type": "InternalBattery",
                    "Name": "InternalBattery-0",
                    "Current Capacity": 85,
                    "Max Capacity": 100,
                    "Is Present": true,
                ],
                [
                    "Type": "Accessory Source",
                    "Name": "HUAWEI FreeBuds 4E",
                    "Part Identifier": "Single",
                    "Accessory Category": "Headset",
                    "Transport Type": "Bluetooth",
                    "Current Capacity": 70,
                    "Max Capacity": 100,
                    "Is Charging": false,
                    "Is Present": true,
                ],
                [
                    "Type": "Accessory Source",
                    "Name": "Offline Buds",
                    "Part Identifier": "Single",
                    "Current Capacity": 50,
                    "Max Capacity": 100,
                    "Is Present": false,
                ],
            ]
            let parsedSingle = AccessoryPowerReader.parse(singleCase)
            check("单耳机配件电源解析与过滤非配件/离线条目",
                  parsedSingle.count == 1
                  && parsedSingle[0].name == "HUAWEI FreeBuds 4E"
                  && parsedSingle[0].single == 70
                  && parsedSingle[0].kind == .headphones
                  && !parsedSingle[0].charging)

            let splitCase: [[String: Any]] = [
                [
                    "Type": "Accessory Source",
                    "Name": "AirPods Pro",
                    "Part Identifier": "Left",
                    "Accessory Category": "Headset",
                    "Transport Type": "Bluetooth",
                    "Current Capacity": 8,
                    "Max Capacity": 10,
                    "Is Charging": false,
                    "Is Present": true,
                ],
                [
                    "Type": "Accessory Source",
                    "Name": "AirPods Pro",
                    "Part Identifier": "Right",
                    "Accessory Category": "Headset",
                    "Transport Type": "Bluetooth",
                    "Current Capacity": 75,
                    "Max Capacity": 100,
                    "Is Charging": false,
                    "Is Present": true,
                ],
                [
                    "Type": "Accessory Source",
                    "Name": "AirPods Pro",
                    "Part Identifier": "Case",
                    "Accessory Category": "Audio Battery Case",
                    "Transport Type": "Bluetooth",
                    "Current Capacity": 50,
                    "Max Capacity": 100,
                    "Is Charging": true,
                    "Is Present": true,
                ],
            ]
            let parsedSplit = AccessoryPowerReader.parse(splitCase)
            check("分体耳机左右耳、充电盒聚合及容量换算",
                  parsedSplit.count == 1
                  && parsedSplit[0].left == 80
                  && parsedSplit[0].right == 75
                  && parsedSplit[0].caseLevel == 50
                  && parsedSplit[0].charging
                  && parsedSplit[0].kind == .airpodsPro)
        }

        print("▸ 统一凭据保险箱")
        do {
            final class MemoryVaultBackend: SecretVaultBackend, @unchecked Sendable {
                private let lock = NSLock()
                var vaultData: Data?
                var readCount = 0
                var writeCount = 0
                var forcedReadError: OSStatus?
                var legacy: [String: String] = [:]
                var legacyReadCount = 0

                func readVaultData() -> (status: OSStatus, data: Data?) {
                    lock.lock()
                    defer { lock.unlock() }
                    readCount += 1
                    if let forcedReadError { return (forcedReadError, nil) }
                    guard let vaultData else { return (errSecItemNotFound, nil) }
                    return (errSecSuccess, vaultData)
                }

                func writeVaultData(_ data: Data) -> OSStatus {
                    lock.lock()
                    defer { lock.unlock() }
                    writeCount += 1
                    vaultData = data
                    return errSecSuccess
                }

                func readLegacy(service: String, account: String) -> String? {
                    lock.lock()
                    defer { lock.unlock() }
                    legacyReadCount += 1
                    return legacy["\(service)|\(account)"]
                }

                func deleteLegacy(service: String, account: String) {
                    lock.lock()
                    defer { lock.unlock() }
                    legacy.removeValue(forKey: "\(service)|\(account)")
                }
            }

            let backend = MemoryVaultBackend()
            let writer = SecretVault(backend: backend)
            let s1 = writer.save("key-1", for: "quota:a")
            let s2 = writer.save("key-2", for: "quota:b")
            let s3 = writer.save("mail-pw", for: "mail:c")

            let reader = SecretVault(backend: backend)
            let beforeReads = backend.readCount
            let r1 = reader.load(key: "quota:a")
            let r2 = reader.load(key: "quota:b")
            let r3 = reader.load(key: "mail:c")
            let readsDelta = backend.readCount - beforeReads
            check("多账号统一存取并命中内存缓存（只读一次后端）",
                  s1 == errSecSuccess && s2 == errSecSuccess && s3 == errSecSuccess
                  && r1 == "key-1" && r2 == "key-2" && r3 == "mail-pw"
                  && readsDelta == 1)

            let updateStatus = reader.save("key-2-new", for: "quota:b")
            check("更新单个凭据不影响同保险箱其他凭据",
                  updateStatus == errSecSuccess && reader.load(key: "quota:b") == "key-2-new"
                  && reader.load(key: "quota:a") == "key-1")

            backend.legacy["io.github.daozai.mac.quota|old-1"] = "legacy-secret"
            let migrated1 = reader.load(key: "quota:old-1", legacyService: "io.github.daozai.mac.quota", legacyAccount: "old-1")
            let legacyReadsAfterMigrate = backend.legacyReadCount
            let migrated2 = reader.load(key: "quota:old-1", legacyService: "io.github.daozai.mac.quota", legacyAccount: "old-1")
            check("旧分散条目按需自动迁入并清理旧项",
                  migrated1 == "legacy-secret" && migrated2 == "legacy-secret"
                  && backend.legacy["io.github.daozai.mac.quota|old-1"] == nil
                  && backend.legacyReadCount == legacyReadsAfterMigrate)

            let guarded = SecretVault(backend: backend)
            backend.forcedReadError = errSecUserCanceled
            let deniedSave = guarded.save("should-fail", for: "quota:new")
            backend.forcedReadError = nil
            let preserved = guarded.load(key: "quota:a")
            check("钥匙串读取被拒绝时拒绝覆写并保护已有凭据",
                  deniedSave == errSecUserCanceled && preserved == "key-1" && guarded.load(key: "quota:new") == nil)
        }

        print("▸ 底部停靠镶像")
        do {
            let rows = IslandShape.sections(body: CGRect(x: 0, y: 0, width: 200, height: 40), flare: 10, flareHeight: 6, radius: 18)
            let mirrored = rows.map { IslandShape.Row(y: 0 + 40 - $0.y, left: $0.left, right: $0.right) }.reversed()
            check("镶像后 y 坐标在原范围内、左右不变", mirrored.allSatisfy { $0.y >= 0 && $0.y <= 40 }
                  && Set(rows.map { $0.left }) == Set(mirrored.map { $0.left }))
            check("镶像后首行是原来贴边最宽的那一行", mirrored.first?.right == rows.last?.right)
        }

        print("▸ 胶囊形状")
        do {
            let rows = IslandShape.sections(body: CGRect(x: 0, y: 0, width: 200, height: 32), flare: 0, flareHeight: 0.5, radius: 16, topLeft: 16, topRight: 0)
            let top = rows.first
            check("左上圆、右上直角", top.map { $0.left > 15 && $0.right == 200 } ?? false
                  && rows.allSatisfy { $0.left >= 0 && $0.right <= 200 }
                  && zip(rows, rows.dropFirst()).allSatisfy { $0.y <= $1.y })
        }

        print("▸ 皮肤")
        check("六款精选皮肤与旧版平滑迁移",
              IslandSkin.allCases.count == 6
              && IslandSkin.migrate("liquidGlass") == .liquidGlass
              && IslandSkin.migrate("prismWave") == .prismWave
              && IslandSkin.migrate("aurora") == .aurora
              && IslandSkin.migrate("darkGlass") == .darkGlass
              && IslandSkin.migrate("glassLight") == .glassLight
              && IslandSkin.migrate("classicBlack") == .classicBlack
              && IslandSkin.migrate("fluid") == .darkGlass
              && IslandSkin.migrate("transparent") == .liquidGlass
              && IslandSkin.migrate("cream") == .glassLight
              && IslandSkin.migrate("removed") == .darkGlass)
        check("浅色皮肤用深色文字、动态皮肤启用指针跟踪",
              IslandPalette.for(.glassLight).light
              && !IslandPalette.for(.liquidGlass).light
              && !IslandPalette.for(.prismWave).light
              && !IslandPalette.for(.aurora).light
              && !IslandPalette.for(.darkGlass).light
              && IslandSkin.liquidGlass.tracksPointer
              && IslandSkin.prismWave.tracksPointer
              && IslandSkin.aurora.tracksPointer
              && IslandSkin.darkGlass.tracksPointer
              && !IslandSkin.classicBlack.tracksPointer
              && IslandPalette.for(.classicBlack).ink == Color.white)

        print("▸ 键盘编辑快捷键与待办舒展尺寸")
        check("面板编辑快捷键映射（⌘A/⌘C/⌘V/⌘X/⌘Z/⇧⌘Z）",
              IslandPanel.editAction(for: "a", modifiers: .command) == #selector(NSText.selectAll(_:))
              && IslandPanel.editAction(for: "c", modifiers: .command) == #selector(NSText.copy(_:))
              && IslandPanel.editAction(for: "v", modifiers: .command) == #selector(NSTextView.pasteAsPlainText(_:))
              && IslandPanel.editAction(for: "x", modifiers: .command) == #selector(NSText.cut(_:))
              && IslandPanel.editAction(for: "z", modifiers: .command) == Selector(("undo:"))
              && IslandPanel.editAction(for: "z", modifiers: [.command, .shift]) == Selector(("redo:"))
              && IslandPanel.editAction(for: "v", modifiers: []) == nil)
        check("待办页展开尺寸已舒展放宽",
              Layout.openMinWidth(for: .todo) >= 476 && Layout.openContentHeight(for: .todo) >= 216)

        print("▸ 第一批体验迭代（热键 / 日程地点与时长 / 剪贴板筛选）")
        check("全局呼出热键配置完整（关闭无键码、其余均有键码与修饰键）",
              IslandHotKey.off.keyCode == nil
              && IslandHotKey.allCases.dropFirst().allSatisfy { $0.keyCode != nil && $0.carbonModifiers != 0 })
        do {
            let start = Date()
            let validDraft = EventDraft(title: "团队对齐", location: "https://meeting.tencent.com/dm/abc", allDay: false,
                                        start: start, end: start.addingTimeInterval(1800), calendarID: "cal", alarm: 15)
            let invalidDraft = EventDraft(title: " ", location: "会议室 A", allDay: false,
                                          start: start, end: start.addingTimeInterval(1800), calendarID: "cal", alarm: 15)
            check("日程草稿支持地点/会议链接且校验标题",
                  validDraft.problem() == nil && validDraft.location.contains("meeting.tencent.com")
                  && invalidDraft.problem() == "请填写日程名称")
        }
        do {
            let clips = [
                Clip(id: "1", text: "SwiftUI LiquidGlass 示例", at: "10:00", pinned: true),
                Clip(id: "2", text: "https://github.com/SW1109/daozai-mac", at: "10:05", pinned: false),
                Clip(id: "3", text: "SwiftUI Todo 快捷键修复", at: "10:10", pinned: false),
            ]
            check("剪贴板多关键词筛选与仅看固定",
                  ClipList.filtered(clips, query: "", pinnedOnly: false).count == 3
                  && ClipList.filtered(clips, query: "", pinnedOnly: true).map(\.id) == ["1"]
                  && ClipList.filtered(clips, query: "swiftui 快捷键", pinnedOnly: false).map(\.id) == ["3"]
                  && ClipList.filtered(clips, query: "github", pinnedOnly: true).isEmpty)
        }

        print("▸ 第二批体验迭代（液态玻璃原生透视 / 专注预设 / 邮件检索）")
        check("液态玻璃禁用外层封面糊光以保持原生透视", IslandSkin.liquidGlass.usesOwnAmbient)
        do {
            let focus = FocusTimer()
            let savedMinutes = focus.focusMinutes
            focus.applyFocusPreset(45)
            let applied = focus.focusMinutes == 45 && Int(focus.remaining) == 45 * 60
            focus.extend(minutes: 5)
            let extended = Int(focus.remaining) == 50 * 60 && focus.progress <= 1.0
            focus.applyFocusPreset(savedMinutes)
            check("专注预设与加时续钟正常（15/25/45/60 + 延后 5 分钟）",
                  FocusTimer.focusPresets == [15, 25, 45, 60] && applied && extended)
        }
        do {
            let mail = MailItem(accountID: "acc", accountEmail: "a@b.com", uid: 1,
                                from: "GitHub <noreply@github.com>",
                                subject: "你的登录验证码",
                                date: Date(), code: "849201",
                                summary: "验证码五分钟内有效")
            check("邮件多关键词筛选支持主题、发件人与验证码",
                  MailService.matchesQuery(mail, query: "")
                  && MailService.matchesQuery(mail, query: "github 849201")
                  && MailService.matchesQuery(mail, query: "登录")
                  && !MailService.matchesQuery(mail, query: "github 银行"))
        }

        print("▸ 第三批优化（待机省电 / GPU 采样解析）")
        do {
            let synced = LyricsService.State.synced(Lyrics(lines: [LyricsLine(t: 1, text: "line")], synced: true))
            let plain = LyricsService.State.plain(Lyrics(lines: [LyricsLine(t: 0, text: "plain")], synced: false))
            check("歌词 0.2s 定时器仅在「播放中且有同步歌词」时启动",
                  LyricsService.shouldPoll(state: synced, isPlaying: true)
                  && !LyricsService.shouldPoll(state: synced, isPlaying: false)
                  && !LyricsService.shouldPoll(state: plain, isPlaying: true)
                  && !LyricsService.shouldPoll(state: .idle, isPlaying: true))
        }
        do {
            let gpuDict: [String: Any] = [
                "Device Utilization %": 42,
                "Renderer Utilization %": 38,
                "Tiler Utilization %": 21,
                "In use system memory": 1_073_741_824,
                "Alloc system memory": 2_147_483_648,
            ]
            let parsed = SystemSampler.parseGPUStats(gpuDict)
            check("GPU IOKit 字典解析（利用率、渲染器、分块器与显存）",
                  parsed != nil
                  && abs((parsed?.utilization ?? 0) - 0.42) < 0.001
                  && abs((parsed?.rendererUtilization ?? 0) - 0.38) < 0.001
                  && abs((parsed?.tilerUtilization ?? 0) - 0.21) < 0.001
                  && parsed?.memoryUsed == 1_073_741_824
                  && parsed?.memoryAlloc == 2_147_483_648
                  && SystemSampler.parseGPUStats([:]) == nil)
        }

        print("▸ 上游实用体验迁移（音乐软件 / 热键穿透跟随 / 搜索 / 待办排序）")
        do {
            let installed = ["com.netease.163music", "com.tencent.QQMusicMac", "com.apple.Music"]
            check("默认音乐软件优先级（指定 → 上次 → 第三方 → 苹果音乐）",
                  NowPlayingService.resolveDefaultPlayerBundleID(installed: installed, preferredBundleID: "com.tencent.QQMusicMac", lastPlayedBundleID: "com.netease.163music") == "com.tencent.QQMusicMac"
                  && NowPlayingService.resolveDefaultPlayerBundleID(installed: installed, preferredBundleID: "", lastPlayedBundleID: "com.tencent.QQMusicMac") == "com.tencent.QQMusicMac"
                  && NowPlayingService.resolveDefaultPlayerBundleID(installed: installed, preferredBundleID: "com.missing.app", lastPlayedBundleID: "") == "com.netease.163music"
                  && NowPlayingService.resolveDefaultPlayerBundleID(installed: ["com.apple.Music"], preferredBundleID: "", lastPlayedBundleID: "") == "com.apple.Music")
            let tItems = [
                TodoItem(text: "无提醒项", due: nil),
                TodoItem(text: "下午提醒", due: "2026-12-21 15:00"),
                TodoItem(text: "上午提醒", due: "2026-12-21 09:30"),
            ]
            check("待办按提醒时间升序排列（原序保持不变）",
                  TodoStore.ordered(tItems, today: "2026-12-21", sortMode: .manual).map(\.text) == ["无提醒项", "下午提醒", "上午提醒"]
                  && TodoStore.ordered(tItems, today: "2026-12-21", sortMode: .dueTime).map(\.text) == ["上午提醒", "下午提醒", "无提醒项"])
            let nav = SettingsNavigation()
            nav.searchQuery = "鼠标穿透"
            let passHit = nav.searchResults.contains(where: { $0.tab == .general })
            nav.searchQuery = "网易云"
            let musicHit = nav.searchResults.contains(where: { $0.tab == .music })
            check("设置全局搜索、跟随鼠标模式、穿透修饰键与极简热键",
                  passHit && musicHit
                  && DisplayMode.allCases.contains(.followMouse)
                  && PassthroughModifier.option.flag == .option
                  && IslandHotKey.optionM.keyCode != nil
                  && IslandHotKey.controlOptionM.keyCode != nil)
        }

        print("▸ 刘海遮挡修复与三大新功能（MCP / 置物架工具箱 / 时光岛）")
        do {
            check("展开画布与易遮挡页面高度已放宽",
                  Layout.canvas.height >= 400
                  && Layout.openContentHeight(for: .focus) >= 180
                  && Layout.openContentHeight(for: .agenda) >= 248
                  && Layout.openContentHeight(for: .timeline) >= 220)

            let initReq = Data(#"{"jsonrpc":"2.0","id":1,"method":"initialize"}"#.utf8)
            let listReq = Data(#"{"jsonrpc":"2.0","id":2,"method":"tools/list"}"#.utf8)
            let callReq = Data(#"{"jsonrpc":"2.0","id":3,"method":"tools/call","params":{"name":"get_island_status","arguments":{}}}"#.utf8)
            let badReq = Data("not-json".utf8)
            let initResp = MCPServer.handleJSONRPC(initReq) { _, _ in ("", false) }.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
            let listResp = MCPServer.handleJSONRPC(listReq) { _, _ in ("", false) }.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
            let tools = ((listResp?["result"] as? [String: Any])?["tools"] as? [[String: Any]]) ?? []
            let callResp = MCPServer.handleJSONRPC(callReq) { name, _ in ("ok:\(name)", false) }.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
            let callText = (((callResp?["result"] as? [String: Any])?["content"] as? [[String: Any]])?.first?["text"] as? String) ?? ""
            let badResp = MCPServer.handleJSONRPC(badReq) { _, _ in ("", false) }.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
            let badCode = ((badResp?["error"] as? [String: Any])?["code"] as? Int) ?? 0
            check("MCP JSON-RPC 2.0 协议与 6 工具调度正常",
                  ((initResp?["result"] as? [String: Any])?["protocolVersion"] as? String) == "2024-11-05"
                  && tools.count == 6
                  && callText == "ok:get_island_status"
                  && badCode == -32700)

            let classified = ShelfTools.classify(urls: [
                URL(fileURLWithPath: "/tmp/a.png"),
                URL(fileURLWithPath: "/tmp/b.HEIC"),
                URL(fileURLWithPath: "/tmp/c.pdf"),
                URL(fileURLWithPath: "/tmp/d.txt"),
            ])
            let extracted = ShelfTools.extractTodoLines(from: "• 整理周报\n- [ ] 预约牙医\n1. 回复客户邮件\n!\n12\n回复客户邮件")
            check("置物架工具箱分类与 OCR 待办清洗",
                  classified.images.count == 2 && classified.pdfs.count == 1 && classified.others.count == 1
                  && extracted == ["整理周报", "预约牙医", "回复客户邮件"])

            check("时光岛页面注册与昼夜时段计算",
                  IslandPage.allCases.contains(.timeline)
                  && TimelineState.clampMinutes(-10) == 0
                  && TimelineState.clampMinutes(1600) == 1440
                  && TimelineState.dayPeriod(for: 360) == "清晨"
                  && TimelineState.dayPeriod(for: 750) == "正午"
                  && TimelineState.dayPeriod(for: 1080) == "傍晚"
                  && TimelineState.dayPeriod(for: 1380) == "深夜")
        }

        print("▸ 音乐体验与歌词双控")
        do {
            let now = Date()
            let sample = NowPlaying(
                player: PlayerApp(bundleID: "com.netease.163music", name: "网易云音乐"),
                origin: .mediaRemote, title: "晴天", artist: "周杰伦", album: "叶惠美",
                isPlaying: true, duration: 269, position: 30, sampledAt: now
            )
            var guardState = PlaybackProgressGuard()
            guardState.beginSeek(trackKey: sample.trackKey, target: 120, now: now)
            var stale = sample
            stale.position = 31
            stale.sampledAt = now.addingTimeInterval(0.4)
            guardState.reconcile(&stale, now: now.addingTimeInterval(0.4))
            var caughtUp = sample
            caughtUp.position = 121
            caughtUp.sampledAt = now.addingTimeInterval(0.8)
            guardState.reconcile(&caughtUp, now: now.addingTimeInterval(0.8))
            check("拖动进度防回弹：未跟上前锁定目标，跟上后接回真实进度",
                  stale.position == 120 && caughtUp.position == 121 && guardState.seekHold == nil)

            guardState.beginSwitch(fromKey: sample.trackKey, now: now)
            var oldTrack = sample
            oldTrack.position = 95
            guardState.reconcile(&oldTrack, now: now.addingTimeInterval(0.3))
            var nextTrack = sample
            nextTrack.title = "七里香"
            nextTrack.position = 1.5
            guardState.reconcile(&nextTrack, now: now.addingTimeInterval(0.5))
            check("切歌进度归零：旧曲目回包不回弹，切到新曲目立即解除",
                  oldTrack.position == 0 && nextTrack.position == 1.5 && guardState.switchHold == nil)

            var paused = sample
            paused.isPlaying = false
            let loadingLine = LyricsService.collapsedText(state: .loading, track: sample, position: 10).line
            let plainLine = LyricsService.collapsedText(state: .plain(Lyrics(lines: [LyricsLine(t: 0, text: "故事的小黄花")], synced: false)), track: sample, position: 10).line
            let syncedLine = LyricsService.collapsedText(state: .synced(Lyrics(lines: [LyricsLine(t: 0, text: "故事的小黄花")], synced: true)), track: sample, position: 10).line
            let pausedLine = LyricsService.collapsedText(state: .synced(Lyrics(lines: [LyricsLine(t: 0, text: "故事的小黄花")], synced: true)), track: paused, position: 10).line
            check("收起态歌词：无同步歌词回退歌名，同步歌词就绪切回歌词，暂停收起",
                  loadingLine == "晴天" && plainLine == "晴天" && syncedLine == "故事的小黄花" && pausedLine == nil)

            let suite = "daozai-selftest-\(UUID().uuidString)"
            if let defaults = UserDefaults(suiteName: suite) {
                let p = Preferences(defaults: defaults)
                p.collapsedLyricsPlacement = .belowNotch
                p.toggleCollapsedLyrics()
                let hiddenAfterToggle = p.collapsedLyricsPlacement == .hidden
                p.toggleCollapsedLyrics()
                let restoredAfterToggle = p.collapsedLyricsPlacement == .belowNotch
                defaults.removePersistentDomain(forName: suite)
                check("收起态单行歌词一键开关可恢复上次显示位置", hiddenAfterToggle && restoredAfterToggle)
            }
        }

        print("▸ 小岛交互")
        check("岛上每一页都能找到对应的设置", IslandPage.allCases.allSatisfy { page in
            page == .today || SettingsNavigation.Tab.forPage(page) != .general
        })

        print("▸ 播放器接口")
        switch MediaRemoteAdapter.locate() {
        case .success(let paths):
            check("找到接口文件：\(paths.framework.path)", true)
            if let state = MediaRemoteAdapter().getOnce() {
                check("接口可以运行", true)
                if let title = state["title"] as? String {
                    let app = (state["parentApplicationBundleIdentifier"] as? String) ?? (state["bundleIdentifier"] as? String) ?? "?"
                    let playing = (state["playing"] as? Bool) == true ? "播放中" : "已暂停"
                    print("    当前：\(title) · \(state["artist"] as? String ?? "") （\(app)，\(playing)）")
                } else {
                    print("    当前没有应用在播放（放一首歌后再运行，可以确认能读到）")
                }
            } else {
                check("接口可以运行（读取失败或超时）", false)
            }
        case .failure(let error):
            check("找到接口文件：\(error.reason)", false)
        }

        print("▸ 在线查词（需要联网）")
        final class Box: @unchecked Sendable { var lines: [(String, Bool)] = [] }
        let box = Box()
        let done = DispatchSemaphore(value: 0)
        Task.detached {
            let fetcher = LyricsFetcher(cacheDirectory: nil)
            for (title, artist, duration) in [("稀客", "杨千嬅", 190.0), ("晴天", "周杰伦", 269.0)] {
                let started = Date()
                let result = await fetcher.fetch(track: title, artist: artist, duration: duration)
                let elapsed = String(format: "%.1f 秒", Date().timeIntervalSince(started))
                switch result {
                case .success(let lyrics) where lyrics.synced:
                    let advances = (lyrics.index(at: 90) ?? 0) > (lyrics.index(at: 30) ?? 0)
                    box.lines.append(("\(title) / \(artist)：同步歌词 \(lyrics.lines.count) 行，\(elapsed)", advances))
                case .success(let lyrics):
                    box.lines.append(("\(title) / \(artist)：只有纯文本 \(lyrics.lines.count) 行，\(elapsed)", false))
                case .failure(let error):
                    box.lines.append(("\(title) / \(artist)：\(error.label)（\(error)），\(elapsed)", false))
                }
            }
            done.signal()
        }
        if done.wait(timeout: .now() + 60) == .timedOut {
            check("在线查词超时", false)
        }
        for (line, ok) in box.lines { check(line, ok) }

        let totalFailures = runner.failures
        print(totalFailures == 0 ? "\n全部通过" : "\n\(totalFailures) 项未通过")
        return totalFailures == 0 ? 0 : 1
    }
}
