import AppKit
import Combine
import Foundation

/// 天气网络请求：Open-Meteo 预报与地理编码，ipwho.is / freeipapi 按网络出口定位。
/// URLSession 会自动使用系统代理设置，所以不需要岛仔 Windows 版那套「直连失败再走代理」的逻辑。
enum WeatherAPI {
    struct Failure: Error, Equatable {
        let message: String
    }

    private static let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 12
        configuration.timeoutIntervalForResource = 20
        configuration.httpCookieStorage = nil
        return URLSession(configuration: configuration)
    }()

    static func json(_ url: URL, service: String) async throws -> Any {
        var request = URLRequest(url: url)
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("Daozai/\(AppVersion.short) (macOS)", forHTTPHeaderField: "User-Agent")
        let received: (Data, URLResponse)
        do {
            received = try await session.data(for: request)
        } catch let error as URLError {
            let reason: String
            switch error.code {
            case .timedOut: reason = "请求超时"
            case .notConnectedToInternet, .networkConnectionLost: reason = "网络不可用"
            case .cannotFindHost, .dnsLookupFailed: reason = "域名解析失败"
            default: reason = "网络连接失败，请检查网络或代理"
            }
            throw Failure(message: "\(service)：\(reason)")
        }
        if let http = received.1 as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            throw Failure(message: "\(service)：服务返回 \(http.statusCode)")
        }
        guard received.0.count <= 1024 * 1024,
              let object = try? JSONSerialization.jsonObject(with: received.0) else {
            throw Failure(message: "\(service)：响应格式无效")
        }
        return object
    }

    /// 已知坐标时只请求一次预报接口。
    static func forecast(_ place: WeatherPlace) async throws -> WeatherSnapshot {
        var components = URLComponents(string: "https://api.open-meteo.com/v1/forecast")!
        components.queryItems = [
            URLQueryItem(name: "latitude", value: String(format: "%.4f", place.lat)),
            URLQueryItem(name: "longitude", value: String(format: "%.4f", place.lon)),
            URLQueryItem(name: "current", value: "temperature_2m,relative_humidity_2m,apparent_temperature,is_day,weather_code,wind_speed_10m"),
            URLQueryItem(name: "daily", value: "weather_code,temperature_2m_max,temperature_2m_min,precipitation_probability_max,sunrise,sunset"),
            URLQueryItem(name: "timezone", value: "auto"),
            URLQueryItem(name: "forecast_days", value: String(WeatherParse.forecastDays)),
        ]
        let value = try await json(components.url!, service: "天气预报")
        guard let object = value as? [String: Any] else { throw Failure(message: "天气预报：响应格式无效") }
        do {
            var snapshot = try WeatherParse.parse(place: place.label, json: object)
            snapshot.position = place
            return snapshot
        } catch let failure as WeatherParse.Failure {
            throw Failure(message: failure.message)
        }
    }

    /// 搜索多个同名地点，保留行政区供用户确认。
    static func searchCities(_ rawName: String) async throws -> [WeatherPlace] {
        let name = rawName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return [] }
        var found: [(place: WeatherPlace, population: Int)] = []
        var lastError: Failure?
        for query in CityQuery.queries(name) {
            var components = URLComponents(string: "https://geocoding-api.open-meteo.com/v1/search")!
            components.queryItems = [
                URLQueryItem(name: "name", value: query),
                URLQueryItem(name: "count", value: "10"),
                URLQueryItem(name: "language", value: "zh"),
                URLQueryItem(name: "format", value: "json"),
            ]
            do {
                if let object = try await json(components.url!, service: "城市搜索") as? [String: Any] {
                    found += CityQuery.candidates(object)
                }
            } catch let failure as Failure {
                lastError = failure
            }
        }
        if found.isEmpty, let lastError { throw lastError }
        return CityQuery.rank(name, found)
    }

    /// 按网络出口定位；国内常见出口能拿到中文城市名。主服务失败时用备用服务。
    static func locate() async throws -> WeatherPlace {
        var lastError = Failure(message: "自动定位暂不可用，请在设置里选择城市")
        for (address, backup) in [("https://ipwho.is/?lang=zh-CN", false), ("https://free.freeipapi.com/api/v1/json", true)] {
            do {
                guard let object = try await json(URL(string: address)!, service: "自动定位") as? [String: Any] else { continue }
                if let place = parseLocation(object, backup: backup) { return place }
                lastError = Failure(message: "自动定位失败，请在设置里选择城市")
            } catch let failure as Failure {
                lastError = failure
            }
        }
        throw lastError
    }

    static func parseLocation(_ value: [String: Any], backup: Bool) -> WeatherPlace? {
        if !backup && (value["success"] as? Bool) != true { return nil }
        guard let lat = (value["latitude"] as? NSNumber)?.doubleValue,
              let lon = (value["longitude"] as? NSNumber)?.doubleValue else { return nil }
        let fields = backup ? ["cityName", "regionName", "countryName"] : ["city", "region", "country"]
        let label = fields.compactMap { (value[$0] as? String)?.trimmingCharacters(in: .whitespaces) }.first { !$0.isEmpty }
        if backup && label == nil { return nil }
        let place = WeatherPlace(lat: lat, lon: lon, label: label ?? "当地", region: value[fields[1]] as? String ?? "")
        return place.isValid ? place : nil
    }
}

/// 天气状态：定时刷新、失败退避、离线时显示上一次结果。
@MainActor
final class WeatherService: ObservableObject {
    /// 自动刷新间隔：Open-Meteo 的实况每 15 分钟更新一次。
    static let interval: TimeInterval = 900
    /// 自动定位结果的复用时长。
    static let locateTTL: TimeInterval = 3 * 3600

    @Published private(set) var snapshot: WeatherSnapshot?
    @Published private(set) var error: String?
    @Published private(set) var loading = false
    /// true = 按网络出口自动定位；false = 使用 `place`。
    @Published private(set) var automatic: Bool
    @Published private(set) var place: WeatherPlace?
    /// 数据来源。和风天气要在设置里填 Host 和 Key。
    @Published private(set) var provider: WeatherProvider
    /// 和风天气的 API Host（Key 在钥匙串里）。
    @Published private(set) var qweatherHost: String
    @Published private(set) var qweatherConfigured: Bool
    /// 本机本月已发出的和风请求数。
    @Published private(set) var qweatherUsage = 0
    /// 凭据被拒、请求过多、到达月上限：暂停自动刷新，等手动刷新或改配置。
    private var paused = false

    private let defaults = UserDefaults.standard
    private var timer: Timer?
    private var wakeObserver: NSObjectProtocol?
    private var task: Task<Void, Never>?
    private var located: (place: WeatherPlace, at: Date)?
    private var failures = 0
    private var nextAttempt = Date.distantPast
    private var lastManual = Date.distantPast

    private enum Keys {
        static let automatic = "weatherAutomatic"
        static let place = "weatherPlace"
        static let snapshot = "weatherSnapshot"
        static let provider = "weatherProvider"
        static let qweatherHost = "qweatherHost"
    }

    init() {
        qweatherHost = defaults.string(forKey: Keys.qweatherHost) ?? ""
        let configured = !(defaults.string(forKey: Keys.qweatherHost) ?? "").isEmpty && QWeather.loadKey() != nil
        qweatherConfigured = configured
        let savedProvider = defaults.string(forKey: Keys.provider).flatMap(WeatherProvider.init(rawValue:)) ?? .openMeteo
        provider = savedProvider == .qweather && !configured ? .openMeteo : savedProvider
        qweatherUsage = QWeather.usage()
        automatic = defaults.object(forKey: Keys.automatic) as? Bool ?? true
        if let data = defaults.data(forKey: Keys.place), let saved = try? JSONDecoder().decode(WeatherPlace.self, from: data), saved.isValid {
            place = saved
        }
        if let data = defaults.data(forKey: Keys.snapshot), let cached = try? JSONDecoder().decode(WeatherSnapshot.self, from: data) {
            snapshot = cached
        }
        // 自动模式下 place 为空；指定城市时 place 必须有值。
        if !automatic && place == nil { automatic = true }
    }

    /// 当前数据源的刷新间隔：Open-Meteo 15 分钟，和风天气 1 小时（省请求次数）。
    var refreshInterval: TimeInterval { provider == .qweather ? QWeather.interval : Self.interval }

    var stale: Bool {
        guard let snapshot else { return true }
        return Date().timeIntervalSince(snapshot.at) >= refreshInterval
    }

    /// 缓存是否属于当前设置的地点（切换城市后旧缓存不能冒充新城市）。
    private var cacheMatches: Bool {
        guard let snapshot else { return false }
        if snapshot.provider != provider { return false }
        if automatic { return snapshot.auto }
        guard let place, let position = snapshot.position else { return false }
        return !snapshot.auto && position.label == place.label && abs(position.lat - place.lat) < 0.01 && abs(position.lon - place.lon) < 0.01
    }

    func start() {
        if !cacheMatches { snapshot = nil }
        refresh(manual: false)
        let timer = Timer(timeInterval: 60, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        timer.tolerance = 10
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
        wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            // 唤醒后网络通常还没恢复，稍等再刷。
            DispatchQueue.main.asyncAfter(deadline: .now() + 8) {
                MainActor.assumeIsolated {
                    guard let self, self.stale else { return }
                    self.nextAttempt = .distantPast
                    self.refresh(manual: false)
                }
            }
        }
    }

    func stop() {
        timer?.invalidate()
        timer = nil
        task?.cancel()
        if let wakeObserver { NSWorkspace.shared.notificationCenter.removeObserver(wakeObserver) }
        wakeObserver = nil
    }

    private func tick() {
        if stale && !paused && Date() >= nextAttempt { refresh(manual: false) }
    }

    /// 手动刷新 30 秒内只生效一次；自动模式下顺便重新定位（换了网络、开了代理）。
    var canRefreshManually: Bool { !loading && Date().timeIntervalSince(lastManual) >= 30 }

    func refreshManually() {
        guard canRefreshManually else { return }
        lastManual = Date()
        if automatic { located = nil }
        paused = false
        refresh(manual: true)
    }

    // MARK: - 数据来源

    func setProvider(_ next: WeatherProvider) {
        guard next != provider else { return }
        guard next == .openMeteo || qweatherConfigured else { return }
        provider = next
        defaults.set(next.rawValue, forKey: Keys.provider)
        paused = false
        failures = 0
        nextAttempt = .distantPast
        snapshot = nil
        error = nil
        refresh(manual: true)
    }

    /// 校验并测试和风天气凭据（会用掉一次请求），通过后保存并切换过去。返回错误说明，成功时为 nil。
    func configureQWeather(host rawHost: String, key rawKey: String) async -> String? {
        let host: String
        switch QWeather.normalizeHost(rawHost) {
        case .success(let value): host = value
        case .failure(let failure): return failure.message
        }
        let typed = rawKey.trimmingCharacters(in: .whitespacesAndNewlines)
        // Key 留空表示沿用钥匙串里已有的那个。
        let key = typed.isEmpty ? (QWeather.loadKey() ?? "") : typed
        guard QWeather.validKey(key) else { return QWeather.Failure.invalid.message }
        do {
            try await QWeather.test(host: host, key: key)
        } catch let failure as QWeather.Failure {
            qweatherUsage = QWeather.usage()
            return failure.message
        } catch {
            return QWeather.Failure.network.message
        }
        qweatherUsage = QWeather.usage()
        guard QWeather.saveKey(key) else { return QWeather.Failure.storage.message }
        qweatherHost = host
        defaults.set(host, forKey: Keys.qweatherHost)
        qweatherConfigured = true
        if provider == .qweather {
            paused = false
            snapshot = nil
            refresh(manual: true)
        } else {
            setProvider(.qweather)
        }
        return nil
    }

    /// 删除和风凭据，切回 Open-Meteo。
    func removeQWeather() {
        QWeather.deleteKey()
        defaults.removeObject(forKey: Keys.qweatherHost)
        qweatherHost = ""
        qweatherConfigured = false
        if provider == .qweather { setProvider(.openMeteo) }
    }

    func useAutomaticLocation() {
        guard !automatic else { return }
        automatic = true
        place = nil
        defaults.set(true, forKey: Keys.automatic)
        defaults.removeObject(forKey: Keys.place)
        snapshot = nil
        error = nil
        refresh(manual: true)
    }

    func use(_ selected: WeatherPlace) {
        automatic = false
        place = selected
        defaults.set(false, forKey: Keys.automatic)
        if let data = try? JSONEncoder().encode(selected) { defaults.set(data, forKey: Keys.place) }
        snapshot = nil
        error = nil
        refresh(manual: true)
    }

    private func refresh(manual: Bool) {
        task?.cancel()
        loading = true
        let wantsAutomatic = automatic
        let target = place
        let source = provider
        let host = qweatherHost
        let key = source == .qweather ? QWeather.loadKey() : nil
        let cachedLocation = located.flatMap { Date().timeIntervalSince($0.at) < Self.locateTTL ? $0.place : nil }

        task = Task { [weak self] in
            do {
                let position: WeatherPlace
                if wantsAutomatic {
                    if let cachedLocation {
                        position = cachedLocation
                    } else {
                        position = try await WeatherAPI.locate()
                        self?.located = (position, Date())
                    }
                } else if let target {
                    position = target
                } else {
                    throw WeatherAPI.Failure(message: "请在设置里选择城市")
                }
                var result: WeatherSnapshot
                if source == .qweather {
                    guard let key else { throw WeatherAPI.Failure(message: "钥匙串里没有和风天气的 Key，请在设置里重新填写") }
                    do {
                        result = try await QWeather.forecast(host: host, key: key, place: position)
                    } catch let failure as QWeather.Failure {
                        if failure.pauses { self?.paused = true }
                        self?.qweatherUsage = QWeather.usage()
                        throw WeatherAPI.Failure(message: "和风天气：" + failure.message)
                    }
                    self?.qweatherUsage = QWeather.usage()
                } else {
                    result = try await WeatherAPI.forecast(position)
                }
                result.auto = wantsAutomatic
                guard !Task.isCancelled, let self else { return }
                // 请求期间改了地点或数据来源：丢掉迟到的结果。
                guard self.provider == source, self.automatic == wantsAutomatic, wantsAutomatic || self.place == target else { return }
                self.snapshot = result
                self.error = nil
                self.failures = 0
                self.nextAttempt = .distantPast
                self.loading = false
                if let data = try? JSONEncoder().encode(result) { self.defaults.set(data, forKey: Keys.snapshot) }
            } catch {
                guard !Task.isCancelled, let self else { return }
                self.loading = false
                self.error = (error as? WeatherAPI.Failure)?.message ?? error.localizedDescription
                // 失败退避：1、2、4、8 分钟……最长 15 分钟。
                self.failures += 1
                // 和风天气按次计费，退避从 2 分钟起。
                let base: Double = self.provider == .qweather ? 120 : 60
                self.nextAttempt = Date().addingTimeInterval(min(base * pow(2, Double(self.failures - 1)), self.refreshInterval))
            }
        }
    }
}

/// 设置里的城市搜索：输入停顿 0.4 秒后搜索，只保留最后一次输入的结果。
@MainActor
final class WeatherCitySearch: ObservableObject {
    @Published var query = "" {
        didSet { schedule() }
    }
    @Published private(set) var results: [WeatherPlace] = []
    @Published private(set) var searching = false
    @Published private(set) var error: String?

    private var task: Task<Void, Never>?

    private func schedule() {
        task?.cancel()
        let text = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else {
            results = []
            error = nil
            searching = false
            return
        }
        searching = true
        task = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 400_000_000)
            guard !Task.isCancelled else { return }
            do {
                let found = try await WeatherAPI.searchCities(text)
                guard !Task.isCancelled, let self, self.query.trimmingCharacters(in: .whitespacesAndNewlines) == text else { return }
                self.results = found
                self.error = found.isEmpty ? "没找到「\(text)」，请试试完整市名或英文名" : nil
                self.searching = false
            } catch {
                guard !Task.isCancelled, let self else { return }
                self.results = []
                self.error = (error as? WeatherAPI.Failure)?.message ?? error.localizedDescription
                self.searching = false
            }
        }
    }

    func clear() {
        task?.cancel()
        query = ""
    }
}
