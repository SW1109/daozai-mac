import AppKit
import CryptoKit
import Foundation
import Security

/// 自动更新：从 GitHub Releases 检查新版本，下载 zip，校验后替换「应用程序」里的岛仔并重新打开。
///
/// 岛仔 Windows 版用自己的更新程序；这里同样不依赖 Sparkle。安全规则：
/// - 只连 api.github.com 和 GitHub 的下载域名，重定向也只允许这些域名；
/// - 新版的 Bundle ID 必须一致、版本号必须和 Release 标签一致；
/// - 新版的代码签名必须完整有效，而且签名证书和正在运行的岛仔是同一张（本机证书或开发者证书）。
///   正在运行的是临时签名（没有证书）时无法确认来源，不自动安装，只打开下载页。
@MainActor
final class Updater: ObservableObject {
    struct Release: Equatable {
        var version: String
        var tag: String
        var notes: String
        var page: URL
        var asset: URL?
        var assetName: String?
        var assetSize: Int
    }

    enum Status: Equatable {
        case idle
        case checking
        case upToDate
        case available(Release)
        case downloading
        case installing
        case failed(String)
    }

    @Published private(set) var status: Status = .idle
    @Published private(set) var lastChecked: Date?
    /// GitHub 仓库，格式 owner/repo。默认取 Info.plist 的 DaozaiUpdateRepo。
    @Published var repo: String {
        didSet { defaults.set(repo, forKey: Keys.repo) }
    }
    @Published var autoCheck: Bool {
        didSet { defaults.set(autoCheck, forKey: Keys.autoCheck) }
    }

    /// 发现新版本（自动检查时）：小岛上弹一条提示。
    var onAvailable: ((Release) -> Void)?

    private let defaults = UserDefaults.standard
    private var timer: Timer?
    private var notified: String?

    private enum Keys {
        static let repo = "updateRepo"
        static let autoCheck = "updateAutoCheck"
        static let lastChecked = "updateLastChecked"
        static let skipped = "updateSkipped"
    }

    nonisolated static let maxAssetSize = 300 * 1024 * 1024

    init() {
        let bundled = Bundle.main.object(forInfoDictionaryKey: "DaozaiUpdateRepo") as? String ?? ""
        repo = defaults.string(forKey: Keys.repo) ?? bundled
        autoCheck = defaults.object(forKey: Keys.autoCheck) as? Bool ?? true
        lastChecked = defaults.object(forKey: Keys.lastChecked) as? Date
    }

    var currentVersion: String { AppVersion.short }

    var repoValid: Bool { Self.normalizeRepo(repo) != nil }

    func start() {
        // 启动 1 分钟后检查一次，之后每 6 小时看看（一天最多真正请求一次）。
        DispatchQueue.main.asyncAfter(deadline: .now() + 60) { [weak self] in
            MainActor.assumeIsolated { self?.autoCheckIfDue() }
        }
        let timer = Timer(timeInterval: 6 * 3600, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.autoCheckIfDue() }
        }
        timer.tolerance = 600
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    func stop() {
        timer?.invalidate()
        timer = nil
    }

    private func autoCheckIfDue() {
        guard autoCheck, repoValid else { return }
        if let lastChecked, Date().timeIntervalSince(lastChecked) < 20 * 3600 { return }
        check(silent: true)
    }

    /// 跳过这个版本：之后自动检查不再提示它。
    func skip(_ release: Release) {
        defaults.set(release.version, forKey: Keys.skipped)
        status = .idle
    }

    // MARK: - 检查

    func check(silent: Bool = false) {
        switch status {
        case .checking, .downloading, .installing: return
        default: break
        }
        guard let repo = Self.normalizeRepo(repo) else {
            if !silent { status = .failed("请先填写 GitHub 仓库，例如 yourname/daozai-mac") }
            return
        }
        status = .checking
        Task { [weak self] in
            do {
                let release = try await Self.fetchLatest(repo: repo)
                guard let self else { return }
                self.lastChecked = Date()
                self.defaults.set(self.lastChecked, forKey: Keys.lastChecked)
                if Self.compare(release.version, self.currentVersion) == .orderedDescending {
                    self.status = .available(release)
                    let skipped = self.defaults.string(forKey: Keys.skipped)
                    if silent && skipped != release.version && self.notified != release.version {
                        self.notified = release.version
                        self.onAvailable?(release)
                    }
                } else {
                    self.status = .upToDate
                }
            } catch {
                guard let self else { return }
                self.status = silent ? .idle : .failed(Self.message(error))
            }
        }
    }

    // MARK: - 安装

    var canInstallInPlace: Bool {
        Bundle.main.bundleURL.pathExtension == "app"
    }

    func install(_ release: Release) {
        guard let asset = release.asset else {
            NSWorkspace.shared.open(release.page)
            return
        }
        guard canInstallInPlace else {
            status = .failed("用 make run 运行时不能自动更新，请用 make install 安装后的岛仔")
            return
        }
        let current = Bundle.main.bundleURL
        guard FileManager.default.isWritableFile(atPath: current.deletingLastPathComponent().path) else {
            status = .failed("没有权限替换 \(current.deletingLastPathComponent().path) 里的岛仔，请手动下载")
            return
        }
        status = .downloading
        Task { [weak self] in
            do {
                let work = try await Self.prepare(release: release, asset: asset, current: current)
                guard let self else { return }
                self.status = .installing
                try Self.launchReplacer(current: current, new: work.app, work: work.directory)
                // 给替换脚本一点时间启动，然后正常退出（关掉子进程、邮箱连接）。
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                    MainActor.assumeIsolated { NSApp.terminate(nil) }
                }
            } catch {
                self?.status = .failed(Self.message(error))
            }
        }
    }

    // MARK: - 实现

    struct Failure: Error {
        let message: String
        init(_ message: String) { self.message = message }
    }

    static func message(_ error: Error) -> String {
        if let failure = error as? Failure { return failure.message }
        if let urlError = error as? URLError {
            switch urlError.code {
            case .timedOut: return "连接 GitHub 超时，请稍后再试"
            case .notConnectedToInternet, .networkConnectionLost: return "网络不可用"
            default: return "连接 GitHub 失败，请检查网络或代理"
            }
        }
        return error.localizedDescription
    }

    /// 接受 owner/repo 或 https://github.com/owner/repo(.git)。
    nonisolated static func normalizeRepo(_ input: String) -> String? {
        var text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        for prefix in ["https://github.com/", "http://github.com/", "github.com/"] where text.lowercased().hasPrefix(prefix) {
            text = String(text.dropFirst(prefix.count))
        }
        if text.hasSuffix(".git") { text = String(text.dropLast(4)) }
        if text.hasSuffix("/") { text = String(text.dropLast()) }
        let parts = text.split(separator: "/", omittingEmptySubsequences: false)
        guard parts.count == 2 else { return nil }
        let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-_.")
        for part in parts {
            guard !part.isEmpty, part.count <= 100, part != ".", part != "..",
                  part.unicodeScalars.allSatisfy({ allowed.contains($0) }) else { return nil }
        }
        return text
    }

    /// 版本号比较：去掉开头的 v，按数字逐段比；「-beta」之类的后缀视为比正式版小。
    nonisolated static func compare(_ a: String, _ b: String) -> ComparisonResult {
        func split(_ text: String) -> (numbers: [Int], pre: Bool) {
            var value = text.trimmingCharacters(in: .whitespaces)
            if value.hasPrefix("v") || value.hasPrefix("V") { value.removeFirst() }
            let pieces = value.split(separator: "-", maxSplits: 1)
            let numbers = (pieces.first ?? "").split(separator: ".").map { Int($0.prefix { $0.isNumber }) ?? 0 }
            return (numbers, pieces.count > 1)
        }
        let x = split(a), y = split(b)
        for index in 0..<max(x.numbers.count, y.numbers.count) {
            let l = index < x.numbers.count ? x.numbers[index] : 0
            let r = index < y.numbers.count ? y.numbers[index] : 0
            if l != r { return l < r ? .orderedAscending : .orderedDescending }
        }
        if x.pre != y.pre { return x.pre ? .orderedAscending : .orderedDescending }
        return .orderedSame
    }

    nonisolated static func allowedHost(_ url: URL?) -> Bool {
        guard let url, url.scheme == "https", let host = url.host?.lowercased() else { return false }
        return host == "github.com" || host == "api.github.com" || host.hasSuffix(".githubusercontent.com")
            || host == "codeload.github.com"
    }

    private final class RedirectGuard: NSObject, URLSessionTaskDelegate {
        func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
            completionHandler(Updater.allowedHost(request.url) ? request : nil)
        }
    }

    nonisolated private static let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 20
        configuration.timeoutIntervalForResource = 600
        configuration.httpCookieStorage = nil
        return URLSession(configuration: configuration, delegate: RedirectGuard(), delegateQueue: nil)
    }()

    nonisolated static func fetchLatest(repo: String) async throws -> Release {
        guard let url = URL(string: "https://api.github.com/repos/\(repo)/releases/latest") else { throw Failure("仓库地址无效") }
        var request = URLRequest(url: url)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("Daozai/\(AppVersion.short) (macOS)", forHTTPHeaderField: "User-Agent")
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw Failure("GitHub 响应无效") }
        switch http.statusCode {
        case 200: break
        case 404: throw Failure("这个仓库还没有发布正式版本（Release），或仓库不存在 / 是私有的")
        case 403, 429: throw Failure("GitHub 请求太频繁，请过一会儿再试")
        default: throw Failure("GitHub 返回 \(http.statusCode)")
        }
        guard data.count <= 2 * 1024 * 1024, let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw Failure("GitHub 响应格式无效")
        }
        return try parseRelease(object)
    }

    nonisolated static func parseRelease(_ object: [String: Any]) throws -> Release {
        guard let tag = object["tag_name"] as? String, !tag.isEmpty else { throw Failure("Release 没有版本标签") }
        var version = tag
        if version.hasPrefix("v") || version.hasPrefix("V") { version.removeFirst() }
        let page = (object["html_url"] as? String).flatMap(URL.init(string:)) ?? URL(string: "https://github.com")!
        let assets = object["assets"] as? [[String: Any]] ?? []
        // 优先名字里带 Daozai / mac 的 zip。
        let zips = assets.filter { ($0["name"] as? String)?.lowercased().hasSuffix(".zip") == true }
        func score(_ asset: [String: Any]) -> Int {
            let name = (asset["name"] as? String ?? "").lowercased()
            return (name.contains("daozai") ? 2 : 0) + (name.contains("mac") ? 1 : 0)
        }
        let chosen = zips.max { score($0) < score($1) }
        let assetURL = (chosen?["browser_download_url"] as? String).flatMap(URL.init(string:))
        return Release(
            version: version,
            tag: tag,
            notes: String((object["body"] as? String ?? "").prefix(4000)),
            page: allowedHost(page) ? page : URL(string: "https://github.com")!,
            asset: allowedHost(assetURL) ? assetURL : nil,
            assetName: chosen?["name"] as? String,
            assetSize: (chosen?["size"] as? NSNumber)?.intValue ?? 0
        )
    }

    /// 下载、解压、校验，返回解压出来的 .app。
    nonisolated static func prepare(release: Release, asset: URL, current: URL) async throws -> (directory: URL, app: URL) {
        if release.assetSize > maxAssetSize { throw Failure("安装包太大（超过 300 MB），已取消") }
        let fm = FileManager.default
        let work = fm.temporaryDirectory.appendingPathComponent("daozai-update-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: work, withIntermediateDirectories: true)
        do {
            var request = URLRequest(url: asset)
            request.setValue("application/octet-stream", forHTTPHeaderField: "Accept")
            request.setValue("Daozai/\(AppVersion.short) (macOS)", forHTTPHeaderField: "User-Agent")
            let (downloaded, response) = try await session.download(for: request)
            guard let http = response as? HTTPURLResponse, http.statusCode == 200 else { throw Failure("下载安装包失败") }
            let size = (try? fm.attributesOfItem(atPath: downloaded.path)[.size] as? NSNumber)?.intValue ?? 0
            if size > maxAssetSize || size == 0 { throw Failure("安装包大小不对，已取消") }
            let zip = work.appendingPathComponent("update.zip")
            try fm.moveItem(at: downloaded, to: zip)

            let unpacked = work.appendingPathComponent("unpacked", isDirectory: true)
            try run("/usr/bin/ditto", ["-x", "-k", zip.path, unpacked.path])
            guard let app = findApp(in: unpacked) else { throw Failure("安装包里没有找到岛仔") }

            guard let bundle = Bundle(url: app), bundle.bundleIdentifier == Bundle.main.bundleIdentifier else {
                throw Failure("安装包里的应用不是岛仔（Bundle ID 不一致），已取消")
            }
            let version = bundle.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
            guard compare(version, release.version) == .orderedSame else {
                throw Failure("安装包版本（\(version)）和发布的版本（\(release.version)）不一致，已取消")
            }
            try verifySignature(new: app, current: current)
            _ = try? run("/usr/bin/xattr", ["-dr", "com.apple.quarantine", app.path])
            return (work, app)
        } catch {
            try? fm.removeItem(at: work)
            throw error
        }
    }

    nonisolated static func findApp(in directory: URL) -> URL? {
        let fm = FileManager.default
        let top = (try? fm.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
        if let app = top.first(where: { $0.pathExtension == "app" }) { return app }
        for folder in top where (try? folder.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true {
            let inner = (try? fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
            if let app = inner.first(where: { $0.pathExtension == "app" }) { return app }
        }
        return nil
    }

    @discardableResult
    nonisolated static func run(_ tool: String, _ arguments: [String]) throws -> Int32 {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: tool)
        process.arguments = arguments
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try process.run()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else { throw Failure("\(URL(fileURLWithPath: tool).lastPathComponent) 失败（\(process.terminationStatus)）") }
        return process.terminationStatus
    }

    /// 签名证书的指纹（叶证书 SHA-256）。临时签名没有证书，返回 nil。
    nonisolated static func leafFingerprint(_ url: URL) -> String? {
        var code: SecStaticCode?
        guard SecStaticCodeCreateWithPath(url as CFURL, [], &code) == errSecSuccess, let code else { return nil }
        var info: CFDictionary?
        guard SecCodeCopySigningInformation(code, SecCSFlags(rawValue: kSecCSSigningInformation), &info) == errSecSuccess,
              let dictionary = info as? [String: Any],
              let certificates = dictionary[kSecCodeInfoCertificates as String] as? [SecCertificate],
              let leaf = certificates.first else { return nil }
        let data = SecCertificateCopyData(leaf) as Data
        return SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    nonisolated static func verifySignature(new: URL, current: URL) throws {
        var code: SecStaticCode?
        guard SecStaticCodeCreateWithPath(new as CFURL, [], &code) == errSecSuccess, let code else {
            throw Failure("读取安装包签名失败，已取消")
        }
        let flags = SecCSFlags(rawValue: kSecCSCheckAllArchitectures | kSecCSCheckNestedCode | kSecCSStrictValidate)
        guard SecStaticCodeCheckValidity(code, flags, nil) == errSecSuccess else {
            throw Failure("安装包签名无效或被改动过，已取消")
        }
        guard let mine = leafFingerprint(current) else {
            throw Failure("当前岛仔是临时签名，无法确认安装包来源。请先运行 make signing-cert 再 make install，或手动下载")
        }
        guard let theirs = leafFingerprint(new), theirs == mine else {
            throw Failure("安装包的签名证书和当前岛仔不一致，已取消（可能不是同一个发布者）")
        }
    }

    /// 等岛仔退出后替换应用并重新打开；失败时还原旧版本。
    static func launchReplacer(current: URL, new: URL, work: URL) throws {
        let script = """
        #!/bin/sh
        pid="$1"; old="$2"; new="$3"; work="$4"
        i=0
        while kill -0 "$pid" 2>/dev/null && [ "$i" -lt 150 ]; do sleep 0.2; i=$((i+1)); done
        backup="${old%.app}.daozai-old.app"
        rm -rf "$backup"
        if mv "$old" "$backup"; then
          if /usr/bin/ditto "$new" "$old"; then
            rm -rf "$backup"
          else
            rm -rf "$old"
            mv "$backup" "$old"
          fi
        fi
        /usr/bin/xattr -dr com.apple.quarantine "$old" 2>/dev/null
        /usr/bin/open "$old"
        rm -rf "$work"
        """
        let scriptURL = work.appendingPathComponent("apply.sh")
        try script.write(to: scriptURL, atomically: true, encoding: .utf8)
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = [scriptURL.path, String(ProcessInfo.processInfo.processIdentifier), current.path, new.path, work.path]
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try process.run()
    }
}
