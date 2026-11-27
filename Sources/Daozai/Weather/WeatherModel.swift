import Foundation

// 天气数据与解析。逐函数移植自岛仔 src/weather.rs（v0.6.70）：Open-Meteo 实况 + 七日预报，WMO 天气代码。

struct WeatherPlace: Codable, Equatable, Identifiable {
    var lat: Double
    var lon: Double
    var label: String
    var region: String = ""

    var id: String { String(format: "%@|%.3f|%.3f", label, lat, lon) }

    var isValid: Bool {
        !label.trimmingCharacters(in: .whitespaces).isEmpty && lat.isFinite && lon.isFinite
            && (-90...90).contains(lat) && (-180...180).contains(lon)
    }
}

struct WeatherDay: Codable, Equatable, Identifiable {
    var label: String
    var date: String
    var high: Double
    var low: Double
    var code: Int
    /// 降水概率（%）
    var rain: Int

    var id: String { date }
}

/// 今天的日出日落（Unix 秒），按所在地时区计算。
struct SunTimes: Codable, Equatable {
    var dayStart: Double
    var dayEnd: Double
    var sunrise: Double
    var sunset: Double
    var timezone: String

    var midpoint: Double { sunrise + (sunset - sunrise) / 2 }

    func clock(_ at: Double) -> String {
        guard let zone = TimeZone(identifier: timezone) else { return "--:--" }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = zone
        formatter.dateFormat = "HH:mm"
        return formatter.string(from: Date(timeIntervalSince1970: at))
    }

    /// 日出到日落之间的进度；夜间返回 nil。
    func progress(_ now: Double) -> Double? {
        guard now >= sunrise, now <= sunset else { return nil }
        return (now - sunrise) / max(sunset - sunrise, 1)
    }
}

struct WeatherSnapshot: Codable, Equatable {
    var place: String
    var position: WeatherPlace?
    /// 来自自动定位。
    var auto: Bool = false
    var temp: Double
    var feels: Double?
    var humidity: Int?
    var wind: Double?
    var code: Int
    var isDay: Bool
    var high: Double?
    var low: Double?
    /// 当地时间 HH:MM
    var sunrise: String?
    var sunset: String?
    var sunTimes: SunTimes?
    var days: [WeatherDay]
    /// 取得这份数据的时间
    var at: Date
    /// 数据源给的天气文字（和风天气）；为空时按天气代码描述。
    var conditionText: String? = nil
    /// 数据来源（WeatherProvider.rawValue）；旧缓存为空，按 Open-Meteo。
    var source: String? = nil

    var description: String { conditionText.flatMap { $0.isEmpty ? nil : $0 } ?? WMO.describe(code) }
    var provider: WeatherProvider { source.flatMap(WeatherProvider.init(rawValue:)) ?? .openMeteo }
    var kind: WeatherKind { WMO.kind(code, day: isDay) }
}

enum WeatherKind: Equatable {
    case sun, moon, partly, partlyNight, cloud, fog, drizzle, rain, shower, snow, thunder

    /// SF Symbols 名称（多色渲染）。
    var symbol: String {
        switch self {
        case .sun: return "sun.max.fill"
        case .moon: return "moon.stars.fill"
        case .partly: return "cloud.sun.fill"
        case .partlyNight: return "cloud.moon.fill"
        case .cloud: return "cloud.fill"
        case .fog: return "cloud.fog.fill"
        case .drizzle: return "cloud.drizzle.fill"
        case .rain: return "cloud.rain.fill"
        case .shower: return "cloud.heavyrain.fill"
        case .snow: return "cloud.snow.fill"
        case .thunder: return "cloud.bolt.rain.fill"
        }
    }
}

enum WMO {
    /// WMO 天气代码 → 图标类型（`day` 决定太阳还是月亮）。
    static func kind(_ code: Int, day: Bool) -> WeatherKind {
        switch code {
        case 0: return day ? .sun : .moon
        case 1, 2: return day ? .partly : .partlyNight
        case 3: return .cloud
        case 45, 48: return .fog
        case 51, 53, 55, 56, 57: return .drizzle
        case 61, 63, 65, 66, 67: return .rain
        case 71, 73, 75, 77: return .snow
        case 80, 81, 82: return .shower
        case 85, 86: return .snow
        case 95, 96, 97, 99: return .thunder
        default: return .cloud
        }
    }

    /// WMO 天气代码 → 中文描述。
    static func describe(_ code: Int) -> String {
        switch code {
        case 0: return "晴"
        case 1: return "晴间多云"
        case 2: return "多云"
        case 3: return "阴"
        case 45, 48: return "雾"
        case 51, 53: return "毛毛雨"
        case 55: return "强毛毛雨"
        case 56, 57, 66, 67: return "冻雨"
        case 61: return "小雨"
        case 63: return "中雨"
        case 65: return "大雨"
        case 71: return "小雪"
        case 73: return "中雪"
        case 75: return "大雪"
        case 77: return "米雪"
        case 80: return "阵雨"
        case 81: return "强阵雨"
        case 82: return "暴雨"
        case 85: return "阵雪"
        case 86: return "强阵雪"
        case 95: return "雷阵雨"
        case 97: return "强雷阵雨"
        case 96, 99: return "雷暴伴冰雹"
        default: return "多云"
        }
    }
}

enum WeatherParse {
    static let forecastDays = 7

    enum Failure: Error, Equatable {
        case missingTemperature
        case incomplete

        var message: String {
            switch self {
            case .missingTemperature: return "天气数据缺少温度"
            case .incomplete: return "天气数据不完整"
            }
        }
    }

    private static func number(_ value: Any?) -> Double? {
        (value as? NSNumber)?.doubleValue
    }

    /// 0 今天、1 明天，之后是「周X」。
    static func dayLabel(_ index: Int, _ date: String) -> String {
        if index == 0 { return "今天" }
        if index == 1 { return "明天" }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "UTC")
        formatter.dateFormat = "yyyy-MM-dd"
        guard let day = formatter.date(from: date) else { return String(date.dropFirst(5)) }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        // weekday：1 = 周日 … 7 = 周六
        let names = ["日", "一", "二", "三", "四", "五", "六"]
        return "周" + names[calendar.component(.weekday, from: day) - 1]
    }

    static func parse(place: String, json: [String: Any], now: Date = Date()) throws -> WeatherSnapshot {
        let current = json["current"] as? [String: Any] ?? [:]
        guard let temp = number(current["temperature_2m"]) else { throw Failure.missingTemperature }
        let daily = json["daily"] as? [String: Any] ?? [:]
        let dates = daily["time"] as? [Any] ?? []
        let codes = daily["weather_code"] as? [Any]
        let highs = daily["temperature_2m_max"] as? [Any]
        let lows = daily["temperature_2m_min"] as? [Any]
        let rains = daily["precipitation_probability_max"] as? [Any]

        func pick(_ list: [Any]?, _ index: Int) -> Double? {
            guard let list, list.indices.contains(index) else { return nil }
            return number(list[index])
        }

        var days: [WeatherDay] = []
        for index in 0..<min(dates.count, forecastDays) {
            let date = dates[index] as? String ?? ""
            days.append(WeatherDay(
                label: dayLabel(index, date),
                date: date,
                high: pick(highs, index) ?? 0,
                low: pick(lows, index) ?? 0,
                code: Int(pick(codes, index) ?? 2),
                rain: Int(pick(rains, index) ?? 0)
            ))
        }
        guard !days.isEmpty else { throw Failure.incomplete }

        // timezone=auto 时 daily.sunrise / sunset 就是当地时间，直接截 HH:MM。
        func hhmm(_ key: String) -> String? {
            guard let list = daily[key] as? [Any], let text = list.first as? String, text.count >= 16 else { return nil }
            let start = text.index(text.startIndex, offsetBy: 11), end = text.index(text.startIndex, offsetBy: 16)
            return String(text[start..<end])
        }

        return WeatherSnapshot(
            place: place,
            temp: temp,
            feels: number(current["apparent_temperature"]),
            humidity: number(current["relative_humidity_2m"]).map { Int($0) },
            wind: number(current["wind_speed_10m"]),
            code: Int(number(current["weather_code"]) ?? 2),
            isDay: (number(current["is_day"]) ?? 1) != 0,
            high: days.first?.high,
            low: days.first?.low,
            sunrise: hhmm("sunrise"),
            sunset: hhmm("sunset"),
            sunTimes: sunTimes(json),
            days: days,
            at: now
        )
    }

    /// 按所在地时区换算今天的日出日落；时区或时间缺失、不合理时返回 nil（不伪造进度）。
    static func sunTimes(_ json: [String: Any]) -> SunTimes? {
        guard let timezone = json["timezone"] as? String, let zone = TimeZone(identifier: timezone),
              let daily = json["daily"] as? [String: Any],
              let date = (daily["time"] as? [Any])?.first as? String,
              let sunriseText = (daily["sunrise"] as? [Any])?.first as? String,
              let sunsetText = (daily["sunset"] as? [Any])?.first as? String else { return nil }

        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = zone
        formatter.dateFormat = "yyyy-MM-dd"
        guard let dayStart = formatter.date(from: date) else { return nil }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        guard let dayEnd = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: dayStart)) else { return nil }
        formatter.dateFormat = "yyyy-MM-dd'T'HH:mm"
        guard let sunrise = formatter.date(from: sunriseText), let sunset = formatter.date(from: sunsetText) else { return nil }
        let start = calendar.startOfDay(for: dayStart)
        guard start <= sunrise, sunrise < sunset, sunset <= dayEnd else { return nil }
        return SunTimes(
            dayStart: start.timeIntervalSince1970,
            dayEnd: dayEnd.timeIntervalSince1970,
            sunrise: sunrise.timeIntervalSince1970,
            sunset: sunset.timeIntervalSince1970,
            timezone: timezone
        )
    }
}

/// 城市搜索的关键词与候选排序。逐函数移植自岛仔 src/weather.rs。
enum CityQuery {
    /// 中文行政区后缀：输入「广州市」时还要查「广州」，地理库里很多城市只收录了不带后缀的名字。
    private static let adminSuffixes: [Character] = ["市", "县", "区", "省"]

    static func isCJK(_ name: String) -> Bool {
        name.unicodeScalars.allSatisfy { (0x4E00...0x9FFF).contains($0.value) }
    }

    /// 去掉行政区后缀后的基础名；去掉后不足两个字（如「津市」）时保留原名。
    static func baseName(_ name: String) -> String {
        guard let last = name.last, adminSuffixes.contains(last), isCJK(name) else { return name }
        let base = String(name.dropLast())
        return base.count >= 2 ? base : name
    }

    /// 省级行政区 → 省会（首府）。
    static let provinceCapitals: [(String, String)] = [
        ("北京", "北京"), ("天津", "天津"), ("上海", "上海"), ("重庆", "重庆"), ("河北", "石家庄"), ("山西", "太原"),
        ("辽宁", "沈阳"), ("吉林", "长春"), ("黑龙江", "哈尔滨"), ("江苏", "南京"), ("浙江", "杭州"), ("安徽", "合肥"),
        ("福建", "福州"), ("江西", "南昌"), ("山东", "济南"), ("河南", "郑州"), ("湖北", "武汉"), ("湖南", "长沙"),
        ("广东", "广州"), ("海南", "海口"), ("四川", "成都"), ("贵州", "贵阳"), ("云南", "昆明"), ("陕西", "西安"),
        ("甘肃", "兰州"), ("青海", "西宁"), ("台湾", "台北"), ("内蒙古", "呼和浩特"), ("广西", "南宁"), ("西藏", "拉萨"),
        ("宁夏", "银川"), ("新疆", "乌鲁木齐"), ("香港", "香港"), ("澳门", "澳门"),
    ]

    static func provinceCapital(_ name: String) -> String? {
        var short = name
        for suffix in ["维吾尔自治区", "壮族自治区", "回族自治区", "自治区", "特别行政区", "省", "市"] where name.hasSuffix(suffix) {
            short = String(name.dropLast(suffix.count))
            break
        }
        return provinceCapitals.first { $0.0 == short }?.1
    }

    static func queries(_ name: String) -> [String] {
        var queries = [name]
        guard name.count >= 2, isCJK(name) else { return queries }
        let base = baseName(name)
        if let capital = provinceCapital(name), capital != base {
            // 「新疆」→ 也查「乌鲁木齐」。直辖市本身就是城市，不额外查。
            queries.append(capital)
        }
        if base != name {
            // 「广州市」→ 也查「广州」。
            queries.append(base)
        } else if !name.hasSuffix("州") {
            // 两字简称只匹配同名乡镇时，也查完整市名。
            queries.insert(name + "市", at: 0)
        }
        return queries
    }

    /// 地理库里的非居住地（机场、车站等）不作为天气地点。
    static func skipFeature(_ code: String) -> Bool {
        ["AIR", "RSTN", "BUS", "PRT", "HTL", "SCH", "HSP"].contains { code.hasPrefix($0) }
    }

    static func candidates(_ json: [String: Any]) -> [(place: WeatherPlace, population: Int)] {
        let results = json["results"] as? [[String: Any]] ?? []
        var out: [(place: WeatherPlace, population: Int)] = []
        for item in results {
            if skipFeature(item["feature_code"] as? String ?? "") { continue }
            guard let rawLabel = item["name"] as? String,
                  let lat = (item["latitude"] as? NSNumber)?.doubleValue,
                  let lon = (item["longitude"] as? NSNumber)?.doubleValue else { continue }
            let label = rawLabel.trimmingCharacters(in: .whitespaces)
            var areas: [String] = []
            for key in ["admin2", "admin1", "country"] {
                if let area = item[key] as? String, !area.isEmpty, area != label, !areas.contains(area) {
                    areas.append(area)
                }
            }
            let place = WeatherPlace(lat: lat, lon: lon, label: label, region: areas.joined(separator: " · "))
            if place.isValid {
                out.append((place, (item["population"] as? NSNumber)?.intValue ?? 0))
            }
        }
        return out
    }

    /// 名字与输入（或去掉后缀的基础名）完全一致的排前面，其次按人口从多到少；坐标几乎重合的同名地点只留一个。
    static func rank(_ name: String, _ found: [(place: WeatherPlace, population: Int)]) -> [WeatherPlace] {
        let base = baseName(name)
        func exact(_ place: WeatherPlace) -> Bool {
            place.label == name || place.label == base || baseName(place.label) == base
        }
        let sorted = found.enumerated().sorted { a, b in
            let ea = exact(a.element.place), eb = exact(b.element.place)
            if ea != eb { return ea }
            if a.element.population != b.element.population { return a.element.population > b.element.population }
            return a.offset < b.offset
        }
        var ranked: [WeatherPlace] = []
        for entry in sorted {
            let place = entry.element.place
            let duplicate = ranked.contains { $0.label == place.label && abs($0.lat - place.lat) < 0.05 && abs($0.lon - place.lon) < 0.05 }
            if !duplicate { ranked.append(place) }
        }
        return ranked
    }
}
