import Foundation
import Security

/// 额度查询专用的网络请求：
/// - 不跟随重定向（带着 Key 被重定向到别的站点是常见的泄露方式；需要时由调用方逐跳校验）；
/// - 15 秒超时、响应最多 1MB；
/// - 走系统代理设置（URLSession 默认行为），不保存 Cookie。
enum QuotaHTTP {
    struct Response {
        var status: Int
        var data: Data
        var headers: [String: String]

        var json: Any? { QJSON.parse(data) }
        var ok: Bool { (200..<300).contains(status) }

        func header(_ name: String) -> String? {
            headers.first { $0.key.caseInsensitiveCompare(name) == .orderedSame }?.value
        }

        /// 429 时服务端建议的等待秒数，限制在 30 秒到 1 小时之间。
        var retryAfter: Int {
            min(max(Int(header("Retry-After") ?? "") ?? 180, 30), 3600)
        }
    }

    private final class NoRedirect: NSObject, URLSessionTaskDelegate {
        func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
            completionHandler(nil)
        }
    }

    private static let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 15
        configuration.timeoutIntervalForResource = 30
        configuration.httpCookieStorage = nil
        configuration.httpShouldSetCookies = false
        configuration.urlCache = nil
        return URLSession(configuration: configuration, delegate: NoRedirect(), delegateQueue: nil)
    }()

    static let maxBody = 1024 * 1024

    static func send(
        _ method: String = "GET",
        _ url: String,
        headers: [String: String] = [:],
        body: Data? = nil,
        timeout: TimeInterval = 15,
        service: String = "额度服务"
    ) async throws -> Response {
        guard let address = URL(string: url), address.scheme == "https" || address.host == "127.0.0.1" || address.host == "localhost" else {
            throw QuotaFailure("\(service)地址无效", retry: 0)
        }
        var request = URLRequest(url: address)
        request.httpMethod = method
        request.timeoutInterval = timeout
        request.httpShouldHandleCookies = false
        if headers["Accept"] == nil { request.setValue("application/json", forHTTPHeaderField: "Accept") }
        if headers["User-Agent"] == nil { request.setValue("Daozai/\(AppVersion.short) (macOS)", forHTTPHeaderField: "User-Agent") }
        for (key, value) in headers { request.setValue(value, forHTTPHeaderField: key) }
        request.httpBody = body

        let received: (Data, URLResponse)
        do {
            received = try await session.data(for: request)
        } catch let error as URLError {
            switch error.code {
            case .timedOut: throw QuotaFailure("\(service)请求超时，稍后自动重试", retry: 30)
            case .notConnectedToInternet, .networkConnectionLost: throw QuotaFailure("网络不可用，稍后自动重试", retry: 30)
            case .cannotFindHost, .dnsLookupFailed: throw QuotaFailure("无法解析\(service)地址，请检查网络或代理", retry: 30)
            case .cancelled: throw CancellationError()
            default: throw QuotaFailure("无法连接\(service)，请检查网络或代理", retry: 30)
            }
        }
        let http = received.1 as? HTTPURLResponse
        guard received.0.count <= maxBody else { throw QuotaFailure("\(service)响应过大", retry: 60) }
        var headerMap: [String: String] = [:]
        for (key, value) in http?.allHeaderFields ?? [:] {
            if let k = key as? String, let v = value as? String { headerMap[k] = v }
        }
        return Response(status: http?.statusCode ?? 0, data: received.0, headers: headerMap)
    }

    static func json(_ method: String, _ url: String, headers: [String: String] = [:], body: Any? = nil, service: String) async throws -> Response {
        var headers = headers
        var payload: Data?
        if let body {
            payload = (body as? String).map { Data($0.utf8) } ?? (try? JSONSerialization.data(withJSONObject: body))
            if headers["Content-Type"] == nil { headers["Content-Type"] = "application/json" }
        }
        return try await send(method, url, headers: headers, body: payload, service: service)
    }

    /// 常见状态码的统一说法。
    static func failure(_ response: Response, service: String, unauthorized: String? = nil) -> QuotaFailure {
        switch response.status {
        case 401: return QuotaFailure(unauthorized ?? "\(service)登录已失效或认证失败，请重新连接", retry: 0)
        case 403: return QuotaFailure("\(service)拒绝了查询（403），请检查权限、地区或网络代理", retry: 60)
        case 404: return QuotaFailure("\(service)没有这个额度接口（404），请核对地址和版本", retry: 60)
        case 429: return QuotaFailure("\(service)请求过于频繁，稍后自动重试", retry: response.retryAfter)
        case 300..<400: return QuotaFailure("\(service)要求重定向，为保护凭据已停止，请核对地址或地区", retry: 0)
        default: return QuotaFailure("\(service)暂不可用（\(response.status)），稍后自动重试", retry: 60)
        }
    }
}

/// 额度凭据（API Key、Cookie、授权令牌）只存在登录钥匙串里，配置里只记引用名。
enum QuotaVault {
    private static let service = "io.github.daozai.mac.quota"

    static func save(_ value: String, for ref: String) throws {
        let base: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: ref,
        ]
        SecItemDelete(base as CFDictionary)
        var item = base
        item[kSecValueData as String] = Data(value.utf8)
        item[kSecAttrLabel as String] = "岛仔 AI 额度凭据"
        item[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        let status = SecItemAdd(item as CFDictionary, nil)
        guard status == errSecSuccess else { throw QuotaFailure("无法把凭据保存到钥匙串（错误 \(status)）", retry: 0) }
    }

    static func load(_ ref: String) -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: ref,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var result: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess, let data = result as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    static func delete(_ ref: String) {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: ref,
        ]
        SecItemDelete(query as CFDictionary)
    }

    static func require(_ account: QuotaAccount) throws -> String {
        guard let ref = account.credential, let secret = load(ref), !secret.isEmpty else {
            throw QuotaFailure("钥匙串里没有找到这个账号的凭据，请重新连接", retry: 0)
        }
        return secret
    }

    static func requireJSON(_ account: QuotaAccount) throws -> [String: Any] {
        guard let object = QJSON.parse(Data(try require(account).utf8)) as? [String: Any] else {
            throw QuotaFailure("保存的凭据格式无效，请重新连接", retry: 0)
        }
        return object
    }
}

/// 校验用户输入的 Key：非空、不含空白和控制字符、不超长。
enum QuotaInput {
    static func key(_ raw: String, name: String = "API Key") throws -> String {
        let key = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty, key.count <= 8192, !key.unicodeScalars.contains(where: { $0.properties.isWhitespace || $0.value < 32 || $0.value == 127 }) else {
            throw QuotaFailure("请输入有效的\(name)", retry: 0)
        }
        return key
    }

    /// Cookie 请求头：允许带「Cookie:」前缀，必须是 ASCII。
    static func cookie(_ raw: String) throws -> String {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if let colon = text.firstIndex(of: ":"), text[..<colon].trimmingCharacters(in: .whitespaces).lowercased() == "cookie" {
            text = String(text[text.index(after: colon)...]).trimmingCharacters(in: .whitespaces)
        }
        guard !text.isEmpty, text.count <= 32768, text.unicodeScalars.allSatisfy({ $0.isASCII && $0.value >= 32 && $0.value != 127 }) else {
            throw QuotaFailure("请粘贴有效的 Cookie 请求头", retry: 0)
        }
        return text
    }

    static func cookieValue(_ header: String, _ name: String) -> String? {
        for part in header.split(separator: ";") {
            let pair = part.split(separator: "=", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
            if pair.count == 2, pair[0] == name, !pair[1].isEmpty { return pair[1] }
        }
        return nil
    }

    /// 站点根地址：必须 HTTPS（自定义脚本允许本机 http），不能带账号、查询参数、片段；保留部署路径。
    static func site(_ raw: String, allowLoopbackHTTP: Bool = false) throws -> String {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !text.contains(" "), !text.contains("\\"), let url = URL(string: text), let host = url.host, !host.isEmpty else {
            throw QuotaFailure("请输入完整的站点地址，例如 https://example.com", retry: 0)
        }
        let loopback = ["localhost", "127.0.0.1", "::1"].contains(host)
        guard url.scheme == "https" || (allowLoopbackHTTP && url.scheme == "http" && loopback) else {
            throw QuotaFailure(allowLoopbackHTTP ? "仅本机回环地址可以使用 HTTP，其他站点请使用 HTTPS" : "站点地址必须使用 HTTPS", retry: 0)
        }
        guard url.user == nil, url.password == nil, url.query == nil, url.fragment == nil else {
            throw QuotaFailure("站点地址不能包含账号、查询参数或片段", retry: 0)
        }
        var result = text
        while result.hasSuffix("/") { result.removeLast() }
        return result
    }
}
