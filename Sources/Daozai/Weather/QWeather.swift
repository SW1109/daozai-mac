import Foundation
import Security

// 和风天气。逐函数移植自岛仔 src/qweather.rs（v0.6.70）：
// - 只接受控制台分配的 *.qweatherapi.com 专属域名，不跟随重定向，Key 只放在请求头里；
// - Key 存钥匙串，不进入设置文件、天气缓存或错误信息；
// - 每次出站请求先计数，本机每月最多 5,000 次，到上限就停止请求。

enum WeatherProvider: String, CaseIterable, Identifiable {
    case openMeteo
    case qweather

    var id: String { rawValue }

    var name: String {
        switch self {
        case .openMeteo: return "Open-Meteo"
        case .qweather: return "和风天气"
        }
    }

    var url: URL {
        switch self {
        case .openMeteo: return URL(string: "https://open-meteo.com/")!
        case .qweather: return URL(string: "https://www.qweather.com/")!
        }
    }
}

enum QWeather {
    static let limit = 5000
    /// 实况刷新间隔（和风实况每小时更新）。
    static let interval: TimeInterval = 3600

    enum Failure: Error, Equatable {
        case invalid, auth, rate, limit, network, response, storage

        var message: String {
            switch self {
            case .invalid: return "请填写有效的官方 API Host 和 API Key。"
            case .auth: return "凭据被拒绝，请检查 Host、Key 和两类 API 权限。"
            case .rate: return "和风请求过于频繁，已暂停自动重试，请稍后手动刷新。"
            case .limit: return "本机本月已达 5,000 次上限，已停止和风请求；可切回 Open-Meteo。"
            case .network: return "无法连接和风天气，请检查网络后重试。"
            case .response: return "和风返回的数据无效或暂不可用。"
            case .storage: return "无法安全保存配置或请求计数，已停止请求。"
            }
        }

        /// 这些错误不自动重试，等用户手动刷新或改配置。
        var pauses: Bool { [.auth, .rate, .limit, .storage].contains(self) }
    }

    // MARK: - Host

    /// 去掉 https://、转小写；必须是 qweatherapi.com 的子域名，不含路径、端口、参数。
    static func normalizeHost(_ input: String) -> Result<String, HostError> {
        let lowered = input.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if lowered.isEmpty { return .failure(HostError(message: "请填写控制台分配的 API Host。")) }
        let host = lowered.hasPrefix("https://") ? String(lowered.dropFirst(8)) : lowered
        let labels = host.split(separator: ".", omittingEmptySubsequences: false)
        let validLabels = labels.allSatisfy { label in
            guard !label.isEmpty, label.count <= 63, let first = label.unicodeScalars.first, let last = label.unicodeScalars.last else { return false }
            func alnum(_ c: Unicode.Scalar) -> Bool { c.isASCII && (CharacterSet.alphanumerics.contains(c)) }
            return alnum(first) && alnum(last) && label.unicodeScalars.allSatisfy { alnum($0) || $0 == "-" }
        }
        guard host.count <= 253, host.hasSuffix(".qweatherapi.com"), validLabels else {
            return .failure(HostError(message: "请填写官方 qweatherapi.com 专属域名，不含路径、端口或其他参数。"))
        }
        return .success(host)
    }

    struct HostError: Error, Equatable {
        let message: String
    }

    static func validKey(_ key: String) -> Bool {
        let trimmed = key.trimmingCharacters(in: .whitespacesAndNewlines)
        return !trimmed.isEmpty && trimmed.utf8.allSatisfy { $0 > 32 && $0 < 127 }
    }

    // MARK: - 钥匙串

    private static let service = "io.github.daozai.mac.weather"
    private static let account = "qweather"

    static func saveKey(_ key: String) -> Bool {
        let base: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
        SecItemDelete(base as CFDictionary)
        var item = base
        item[kSecValueData as String] = Data(key.utf8)
        item[kSecAttrLabel as String] = "岛仔 和风天气 API Key"
        item[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        return SecItemAdd(item as CFDictionary, nil) == errSecSuccess
    }

    static func loadKey() -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var result: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess, let data = result as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    static func deleteKey() {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
        SecItemDelete(query as CFDictionary)
    }

    // MARK: - 每月请求计数

    private static let usageKey = "qweatherUsage"
    private static let usageLock = NSLock()

    static func month(_ date: Date = Date()) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM"
        return formatter.string(from: date)
    }

    static func usage(defaults: UserDefaults = .standard) -> Int {
        usageLock.lock()
        defer { usageLock.unlock() }
        guard let saved = defaults.dictionary(forKey: usageKey), saved["month"] as? String == month() else { return 0 }
        return saved["attempts"] as? Int ?? 0
    }

    /// 先记一次再发请求；到上限就不发。
    static func reserve(defaults: UserDefaults = .standard, now: Date = Date()) throws {
        usageLock.lock()
        defer { usageLock.unlock() }
        let current = month(now)
        var attempts = 0
        if let saved = defaults.dictionary(forKey: usageKey), saved["month"] as? String == current {
            attempts = saved["attempts"] as? Int ?? 0
        }
        if attempts >= limit { throw Failure.limit }
        defaults.set(["month": current, "attempts": attempts + 1], forKey: usageKey)
    }

    // MARK: - 请求

    private final class NoRedirect: NSObject, URLSessionTaskDelegate {
        func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
            completionHandler(nil)
        }
    }

    private static let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 18
        configuration.timeoutIntervalForResource = 25
        configuration.httpCookieStorage = nil
        configuration.urlCache = nil
        return URLSession(configuration: configuration, delegate: NoRedirect(), delegateQueue: nil)
    }()

    static func request(host: String, key: String, path: String, query: [URLQueryItem]) async throws -> [String: Any] {
        guard case .success(let normalized) = normalizeHost(host), normalized == host, validKey(key) else { throw Failure.invalid }
        var components = URLComponents()
        components.scheme = "https"
        components.host = host
        components.path = path
        components.queryItems = query
        guard let url = components.url else { throw Failure.invalid }
        try reserve()
        var request = URLRequest(url: url)
        request.setValue(key.trimmingCharacters(in: .whitespacesAndNewlines), forHTTPHeaderField: "X-QW-Api-Key")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        let received: (Data, URLResponse)
        do {
            received = try await session.data(for: request)
        } catch {
            throw Failure.network
        }
        guard let http = received.1 as? HTTPURLResponse else { throw Failure.response }
        switch http.statusCode {
        case 200: break
        case 401, 403: throw Failure.auth
        case 429: throw Failure.rate
        default: throw Failure.response
        }
        guard received.0.count <= 1024 * 1024, let object = try? JSONSerialization.jsonObject(with: received.0) as? [String: Any] else {
            throw Failure.response
        }
        return try check(object)
    }

    /// 和风有时 HTTP 200 但在 code 里报错。
    static func check(_ object: [String: Any]) throws -> [String: Any] {
        switch object["code"] as? String {
        case "401"?, "402"?, "403"?: throw Failure.auth
        case "429"?: throw Failure.rate
        case "404"?, "200"?, nil: return object
        default: throw Failure.response
        }
    }

    static func weather(host: String, key: String, place: WeatherPlace, daily: Bool) async throws -> [String: Any] {
        var query = [URLQueryItem(name: "localTime", value: "true"), URLQueryItem(name: "lang", value: "zh")]
        if daily { query.append(URLQueryItem(name: "days", value: "7")) }
        let path = String(format: "/weather/v1/%@/%.2f/%.2f", daily ? "daily" : "current", place.lat, place.lon)
        return try await request(host: host, key: key, path: path, query: query)
    }

    /// 实况 + 七日预报，合成一份快照。
    static func forecast(host: String, key: String, place: WeatherPlace, now: Date = Date()) async throws -> WeatherSnapshot {
        async let currentJSON = weather(host: host, key: key, place: place, daily: false)
        async let dailyJSON = weather(host: host, key: key, place: place, daily: true)
        let current = try await currentJSON
        let daily = try await dailyJSON
        return try snapshot(place: place, current: current, daily: daily, now: now)
    }

    /// 保存前测一下：用北京的坐标请求一次实况。
    static func test(host: String, key: String) async throws {
        let place = WeatherPlace(lat: 39.90, lon: 116.40, label: "北京")
        let current = try await weather(host: host, key: key, place: place, daily: false)
        _ = try parseCurrent(current, zone: TimeZone(identifier: "Asia/Shanghai")!, now: Date())
    }

    // MARK: - 解析

    /// 和风天气代码 → 现有图标用的 WMO 代码；原始天气文字随实况保留。
    static func iconCode(_ text: String?) -> Int {
        switch Int(text ?? "") ?? 999 {
        case 100, 150: return 0
        case 101, 102, 103, 151, 152, 153: return 2
        case 104: return 3
        case 300: return 80
        case 301: return 81
        case 302: return 95
        case 303: return 97
        case 304: return 99
        case 305, 314, 399: return 61
        case 306, 315: return 63
        case 307, 308, 310...312, 316...318: return 65
        case 309: return 51
        case 313: return 66
        case 400, 408, 499: return 71
        case 401, 409: return 73
        case 402, 403, 410: return 75
        case 404...406: return 77
        case 407: return 85
        case 500...515: return 45
        default: return 3
        }
    }

    /// {"value": 21.5, "unit": "°C"} → 摄氏度；也接受 K 和 °F。
    static func temperature(_ value: Any?) -> Double? {
        guard let object = value as? [String: Any], let number = (object["value"] as? NSNumber)?.doubleValue,
              let unit = object["unit"] as? String else { return nil }
        switch unit {
        case "°C": return number
        case "K": return number - 273.15
        case "°F": return (number - 32) / 1.8
        default: return nil
        }
    }

    static func timestamp(_ value: Any?) -> Date? {
        guard let text = value as? String else { return nil }
        let full = ISO8601DateFormatter()
        full.formatOptions = [.withInternetDateTime]
        if let date = full.date(from: text) { return date }
        full.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = full.date(from: text) { return date }
        // 2026-11-07T06:32+08:00（没有秒）
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd'T'HH:mmxxx"
        return formatter.date(from: text)
    }

    /// 从带偏移量的时间里取当地时区（坐标接口不返回时区名）。
    static func zone(from value: Any?) -> TimeZone? {
        guard let text = value as? String else { return nil }
        if text.hasSuffix("Z") { return TimeZone(secondsFromGMT: 0) }
        let scalars = Array(text)
        guard scalars.count >= 6 else { return nil }
        let tail = String(scalars.suffix(6))
        let sign: Int
        if tail.hasPrefix("+") { sign = 1 } else if tail.hasPrefix("-") { sign = -1 } else { return nil }
        let parts = tail.dropFirst().split(separator: ":")
        guard parts.count == 2, let hours = Int(parts[0]), let minutes = Int(parts[1]) else { return nil }
        return TimeZone(secondsFromGMT: sign * (hours * 3600 + minutes * 60))
    }

    static func parseCurrent(_ value: [String: Any], zone: TimeZone, now: Date) throws -> (temp: Double, feels: Double?, humidity: Int?, wind: Double?, code: Int, text: String?, isDay: Bool, valid: Date) {
        guard let valid = timestamp(value["validTime"]), let temp = temperature(value["temperature"]) else { throw Failure.response }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        let hour = calendar.component(.hour, from: valid)
        var humidity: Int?
        if let number = (value["humidity"] as? NSNumber)?.doubleValue, (0...1).contains(number) {
            humidity = Int((number * 100).rounded())
        }
        var wind: Double?
        if let speed = (value["wind"] as? [String: Any])?["speed"] as? [String: Any],
           let number = (speed["value"] as? NSNumber)?.doubleValue {
            switch speed["unit"] as? String {
            case "m/s"?: wind = number * 3.6
            case "km/h"?: wind = number
            default: wind = nil
            }
        }
        let condition = value["condition"] as? [String: Any]
        return (temp, temperature(value["feelsLike"]), humidity, wind, iconCode(condition?["code"] as? String),
                condition?["text"] as? String, (6..<18).contains(hour), min(valid, now))
    }

    static func parseDaily(_ value: [String: Any], zone: TimeZone, now: Date) throws -> (days: [WeatherDay], sun: SunTimes?) {
        guard let list = value["days"] as? [[String: Any]] else { throw Failure.response }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        let today = calendar.startOfDay(for: now)
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = zone
        formatter.dateFormat = "yyyy-MM-dd"

        var days: [WeatherDay] = []
        var sun: SunTimes?
        for day in list {
            guard let start = timestamp(day["forecastStartTime"]) else { throw Failure.response }
            let astro = day["astro"] as? [String: Any]
            let rise = timestamp(astro?["sunrise"])
            let set = timestamp(astro?["sunset"])
            // 逐日预报可能从当地早晨开始，以日出所在的当地日期为准；没有日出时用区间起始日期。
            let date = calendar.startOfDay(for: rise ?? start)
            if date < today { continue }
            if date == today, let rise, let set, let end = calendar.date(byAdding: .day, value: 1, to: date),
               date <= rise, rise < set, set <= end {
                sun = SunTimes(dayStart: date.timeIntervalSince1970, dayEnd: end.timeIntervalSince1970,
                               sunrise: rise.timeIntervalSince1970, sunset: set.timeIntervalSince1970, timezone: zone.identifier)
            }
            var probability = 0.0
            for part in ["daytime", "nighttime"] {
                if let precipitation = (day[part] as? [String: Any])?["precipitation"] as? [String: Any],
                   let number = (precipitation["probability"] as? NSNumber)?.doubleValue, (0...1).contains(number) {
                    probability = max(probability, number)
                }
            }
            guard let high = temperature(day["temperatureMax"]), let low = temperature(day["temperatureMin"]) else { throw Failure.response }
            let dateText = formatter.string(from: date)
            let code = ((day["daytime"] as? [String: Any])?["condition"] as? [String: Any])?["code"] as? String
            days.append(WeatherDay(label: WeatherParse.dayLabel(days.count, dateText), date: dateText, high: high, low: low,
                                   code: iconCode(code), rain: Int((probability * 100).rounded())))
            if days.count >= WeatherParse.forecastDays { break }
        }
        if days.isEmpty { throw Failure.response }
        return (days, sun)
    }

    static func snapshot(place: WeatherPlace, current: [String: Any], daily: [String: Any], now: Date) throws -> WeatherSnapshot {
        let firstDay = (daily["days"] as? [[String: Any]])?.first
        let zone = zone(from: firstDay?["forecastStartTime"]) ?? zone(from: current["validTime"]) ?? TimeZone.current
        let now_ = try parseCurrent(current, zone: zone, now: now)
        let parsed = try parseDaily(daily, zone: zone, now: now)
        var isDay = now_.isDay
        var sunrise: String?
        var sunset: String?
        if let sun = parsed.sun {
            sunrise = sun.clock(sun.sunrise)
            sunset = sun.clock(sun.sunset)
            let t = now.timeIntervalSince1970
            isDay = t >= sun.sunrise && t < sun.sunset
        }
        var snapshot = WeatherSnapshot(
            place: place.label,
            temp: now_.temp,
            feels: now_.feels,
            humidity: now_.humidity,
            wind: now_.wind,
            code: now_.code,
            isDay: isDay,
            high: parsed.days.first?.high,
            low: parsed.days.first?.low,
            sunrise: sunrise,
            sunset: sunset,
            sunTimes: parsed.sun,
            days: parsed.days,
            at: now_.valid
        )
        snapshot.position = place
        snapshot.conditionText = now_.text
        snapshot.source = WeatherProvider.qweather.rawValue
        return snapshot
    }
}
