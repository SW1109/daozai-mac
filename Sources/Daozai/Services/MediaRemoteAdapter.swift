import Foundation

/// 通用「正在播放」来源：网易云、QQ 音乐、Spotify、「音乐」、浏览器……任何向系统报告播放信息的应用。
///
/// macOS 15.4 起，第三方应用不能直接调用系统私有的 MediaRemote 框架。
/// mediaremote-adapter 借系统自带、有权限的 /usr/bin/perl 加载一个小框架代为读取，
/// 再把变化逐行以 JSON 输出到标准输出（vendor/mediaremote-adapter）。
///
/// 本类负责：找到脚本和框架、维持 `stream` 子进程（退出后退避重启）、合并增量数据、发送控制命令。
/// 回调都在主线程。
final class MediaRemoteAdapter: @unchecked Sendable {
    enum Status: Equatable {
        /// 正在启动，还没收到第一行数据。
        case starting
        case running
        /// 缺少文件，或者连续启动失败。岛仔改用 AppleScript 读取「音乐」和 Spotify。
        case unavailable(String)

        var isRunning: Bool { self == .running }
    }

    struct Paths {
        let perl: URL
        let script: URL
        let framework: URL
    }

    /// 找不到接口文件的原因。Result 的失败类型必须遵循 Error，不能直接用 String。
    struct LocateError: Error {
        let reason: String
    }

    /// 合并后的完整播放信息（空字典 = 当前没有任何应用在播放）。
    var onState: (([String: Any]) -> Void)?
    var onStatus: ((Status) -> Void)?

    private let queue = DispatchQueue(label: "daozai.mediaremote")
    private var paths: Paths?
    private var process: Process?
    private var buffer = Data()
    private var state: [String: Any] = [:]
    private var stopping = false
    private var startedAt = Date()
    private var quickFailures = 0
    private var restartDelay: TimeInterval = 1
    private var receivedData = false

    // MARK: - 定位

    /// 依次查找：.app 包内 → 环境变量 DAOZAI_ADAPTER_DIR（make run 会设置）→ 从可执行文件往上找 build/adapter。
    static func locate() -> Result<Paths, LocateError> {
        let perl = URL(fileURLWithPath: "/usr/bin/perl")
        guard FileManager.default.isExecutableFile(atPath: perl.path) else {
            return .failure(LocateError(reason: "系统里没有 /usr/bin/perl"))
        }

        var candidates: [(script: URL, framework: URL)] = []
        let bundle = Bundle.main
        if let resources = bundle.resourceURL, let frameworks = bundle.privateFrameworksURL {
            candidates.append((
                resources.appendingPathComponent("mediaremote-adapter.pl"),
                frameworks.appendingPathComponent("MediaRemoteAdapter.framework")
            ))
        }
        if let dir = ProcessInfo.processInfo.environment["DAOZAI_ADAPTER_DIR"], !dir.isEmpty {
            let base = URL(fileURLWithPath: dir, isDirectory: true)
            candidates.append((
                base.appendingPathComponent("mediaremote-adapter.pl"),
                base.appendingPathComponent("MediaRemoteAdapter.framework")
            ))
        }
        var directory = URL(fileURLWithPath: CommandLine.arguments.first ?? "").resolvingSymlinksInPath().deletingLastPathComponent()
        for _ in 0..<8 {
            let base = directory.appendingPathComponent("build/adapter", isDirectory: true)
            candidates.append((
                base.appendingPathComponent("mediaremote-adapter.pl"),
                base.appendingPathComponent("MediaRemoteAdapter.framework")
            ))
            let parent = directory.deletingLastPathComponent()
            if parent.path == directory.path { break }
            directory = parent
        }

        let fm = FileManager.default
        for candidate in candidates {
            let binary = candidate.framework.appendingPathComponent("MediaRemoteAdapter")
            if fm.fileExists(atPath: candidate.script.path), fm.fileExists(atPath: binary.path) {
                // 脚本要求绝对路径。
                return .success(Paths(
                    perl: perl,
                    script: candidate.script.standardizedFileURL,
                    framework: candidate.framework.standardizedFileURL
                ))
            }
        }
        return .failure(LocateError(reason: "没有找到播放器接口文件（先运行 make adapter）"))
    }

    // MARK: - 生命周期

    func start() {
        queue.async { [self] in
            stopping = false
            switch Self.locate() {
            case .success(let found):
                paths = found
                launch()
            case .failure(let error):
                report(.unavailable(error.reason))
            }
        }
    }

    func stop() {
        queue.sync {
            stopping = true
            process?.standardOutput.flatMap { $0 as? Pipe }?.fileHandleForReading.readabilityHandler = nil
            if let process, process.isRunning {
                process.terminate()
            }
            process = nil
        }
    }

    private func launch() {
        guard let paths, !stopping else { return }
        let process = Process()
        process.executableURL = paths.perl
        process.arguments = [
            paths.script.path, paths.framework.path,
            "stream", "--micros", "--debounce=80",
        ]
        let output = Pipe()
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice

        buffer.removeAll(keepingCapacity: true)
        state = [:]
        receivedData = false

        output.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let chunk = handle.availableData
            guard let self else { return }
            self.queue.async { self.consume(chunk) }
        }
        process.terminationHandler = { [weak self] finished in
            guard let self else { return }
            self.queue.async { self.terminated(finished, pipe: output) }
        }

        do {
            startedAt = Date()
            report(.starting)
            try process.run()
            self.process = process
        } catch {
            output.fileHandleForReading.readabilityHandler = nil
            report(.unavailable("无法启动 perl：\(error.localizedDescription)"))
        }
    }

    private func terminated(_ finished: Process, pipe: Pipe) {
        pipe.fileHandleForReading.readabilityHandler = nil
        guard finished === process, !stopping else { return }
        process = nil
        deliver([:])

        // 刚启动就退出、一行数据都没给：多半是系统更新后接口失效。连续三次就放弃，改用 AppleScript。
        let lived = Date().timeIntervalSince(startedAt)
        if !receivedData && lived < 5 {
            quickFailures += 1
        } else {
            quickFailures = 0
            restartDelay = 1
        }
        if quickFailures >= 3 {
            report(.unavailable("播放器接口启动后立即退出（代码 \(finished.terminationStatus)），可能已被系统更新限制"))
            return
        }
        report(.starting)
        let delay = restartDelay
        restartDelay = min(restartDelay * 2, 30)
        queue.asyncAfter(deadline: .now() + delay) { [weak self] in self?.launch() }
    }

    // MARK: - 解析

    private func consume(_ chunk: Data) {
        guard !chunk.isEmpty else { return }
        buffer.append(chunk)
        while let newline = buffer.firstIndex(of: 0x0A) {
            let line = buffer.subdata(in: buffer.startIndex..<newline)
            buffer.removeSubrange(buffer.startIndex...newline)
            handle(line: line)
        }
        // 单行超过 16MB 视为异常，丢弃避免内存无限增长（封面一般几百 KB）。
        if buffer.count > 16 * 1024 * 1024 {
            buffer.removeAll()
        }
    }

    private func handle(line: Data) {
        guard !line.isEmpty,
              let object = try? JSONSerialization.jsonObject(with: line),
              let message = object as? [String: Any],
              (message["type"] as? String) == "data" else { return }
        let payload = message["payload"] as? [String: Any] ?? [:]
        let diff = message["diff"] as? Bool ?? false

        if diff {
            for (key, value) in payload {
                if value is NSNull {
                    state.removeValue(forKey: key)
                } else {
                    state[key] = value
                }
            }
        } else {
            state = payload.filter { !($0.value is NSNull) }
        }

        if !receivedData {
            receivedData = true
            quickFailures = 0
            restartDelay = 1
            report(.running)
        }
        deliver(state)
    }

    private func deliver(_ snapshot: [String: Any]) {
        let copy = snapshot
        DispatchQueue.main.async { [weak self] in self?.onState?(copy) }
    }

    private func report(_ status: Status) {
        DispatchQueue.main.async { [weak self] in self?.onStatus?(status) }
    }

    // MARK: - 控制

    /// MediaRemote 命令编号（vendor/mediaremote-adapter/src/private/MediaRemote.h）。
    enum Command: Int {
        case play = 0
        case pause = 1
        case togglePlayPause = 2
        case nextTrack = 4
        case previousTrack = 5
    }

    func send(_ command: Command, completion: (@Sendable (Bool) -> Void)? = nil) {
        run(["send", String(command.rawValue)], completion: completion)
    }

    /// 跳到指定位置（秒）。
    func seek(to seconds: Double, completion: (@Sendable (Bool) -> Void)? = nil) {
        let micros = max(0, Int((seconds * 1_000_000).rounded()))
        run(["seek", String(micros)], completion: completion)
    }

    /// 一次性读取（自检用）。超时或失败返回 nil；没有任何播放时返回空字典。
    func getOnce(timeout: TimeInterval = 5) -> [String: Any]? {
        guard case .success(let paths) = Self.locate() else { return nil }
        let process = Process()
        process.executableURL = paths.perl
        process.arguments = [paths.script.path, paths.framework.path, "get", "--micros", "--no-artwork"]
        let output = Pipe()
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        let finished = DispatchSemaphore(value: 0)
        process.terminationHandler = { _ in finished.signal() }
        do { try process.run() } catch { return nil }
        if finished.wait(timeout: .now() + timeout) == .timedOut {
            process.terminate()
            return nil
        }
        let data = output.fileHandleForReading.readDataToEndOfFile()
        guard process.terminationStatus == 0,
              let object = try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed]) else { return nil }
        return object as? [String: Any] ?? [:]
    }

    private func run(_ arguments: [String], completion: (@Sendable (Bool) -> Void)?) {
        queue.async { [self] in
            guard let paths else {
                completion?(false)
                return
            }
            let process = Process()
            process.executableURL = paths.perl
            process.arguments = [paths.script.path, paths.framework.path] + arguments
            process.standardOutput = FileHandle.nullDevice
            process.standardError = FileHandle.nullDevice
            process.terminationHandler = { finished in
                let ok = finished.terminationStatus == 0
                DispatchQueue.main.async { completion?(ok) }
            }
            do {
                try process.run()
            } catch {
                DispatchQueue.main.async { completion?(false) }
            }
        }
    }
}
