import AppKit
import Combine

/// 性能页的分页：总览，以及五类硬件各自的详情（CPU、GPU、内存、磁盘、网络）。
enum PerformanceView: String, CaseIterable, Identifiable {
    case overview, cpu, gpu, memory, disk, network

    var id: String { rawValue }

    var label: String {
        switch self {
        case .overview: return "总览"
        case .cpu: return "CPU"
        case .gpu: return "GPU"
        case .memory: return "内存"
        case .disk: return "磁盘"
        case .network: return "网络"
        }
    }
}

/// 程序排行里的一行。
struct ProcessUsage: Identifiable, Equatable {
    var name: String
    var value: Double
    var id: String { name }
}

/// 性能页：只在页面打开时每秒采样，平时不占资源。保留最近一分钟用于折线图（对应岛仔 performance.rs）。
@MainActor
final class PerformanceService: ObservableObject {
    @Published private(set) var latest: SystemSample?
    /// 最近 60 次采样（约一分钟）。
    @Published private(set) var history: [SystemSample] = []
    /// 占用 CPU 最多的几个应用（每 3 秒更新）。
    @Published private(set) var topApps: [(name: String, cpu: Double)] = []
    /// 详情页的排行：CPU、内存（字节）、磁盘读写（字节/秒）。
    @Published private(set) var topCPU: [ProcessUsage] = []
    @Published private(set) var topMemory: [ProcessUsage] = []
    @Published private(set) var topDisk: [ProcessUsage] = []
    @Published private(set) var volumes: [SystemSampler.Volume] = []
    /// 岛上正在看哪一页（不保存，下次展开回到总览）。
    @Published var view: PerformanceView = .overview {
        didSet { if view != oldValue { ticks = 0 } }
    }

    private let sampler = SystemSampler()
    private let queue = DispatchQueue(label: "daozai.performance", qos: .utility)
    private var timer: Timer?
    private var ticks = 0
    private var collectTopApps = false
    private var cancellables = Set<AnyCancellable>()

    /// 有人在看时才采样：性能页可见、或者设置里打开了收起态实时网速。
    func bind(visible: AnyPublisher<Bool, Never>, collectTopApps: AnyPublisher<Bool, Never>) {
        visible
            .removeDuplicates()
            .sink { [weak self] on in on ? self?.resume() : self?.pause() }
            .store(in: &cancellables)
        collectTopApps
            .removeDuplicates()
            .sink { [weak self] on in
                self?.collectTopApps = on
                if on { self?.ticks = 0 } else { self?.view = .overview }
            }
            .store(in: &cancellables)
    }

    func stop() {
        cancellables.removeAll()
        pause()
    }

    /// 最近一分钟里某项读数的峰值。
    func peak(_ value: (SystemSample) -> Double) -> Double {
        history.map(value).max() ?? 0
    }

    private func resume() {
        guard timer == nil else { return }
        ticks = 0
        tick()
        let timer = Timer(timeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        timer.tolerance = 0.1
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    private func pause() {
        timer?.invalidate()
        timer = nil
    }

    private func tick() {
        let sampler = self.sampler
        let page = collectTopApps
        let view = self.view
        // 程序排行用 ps，每 3 秒一次；磁盘详情页才逐个读程序的读写量；分区容量 10 秒读一次。
        let wantsTop = page && (ticks % 3 == 0)
        let wantsIO = page && view == .disk
        let wantsVolumes = page && (view == .disk || view == .overview) && (ticks % 10 == 0)
        ticks += 1
        queue.async { [weak self] in
            let sample = sampler.sample()
            let top = wantsTop ? TopProcesses.read(limit: 5) : nil
            let io = wantsIO ? sampler.processIO(limit: 4) : nil
            let volumes = wantsVolumes ? SystemSampler.volumes() : nil
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard let self, self.timer != nil else { return }
                    if let sample {
                        self.latest = sample
                        self.history.append(sample)
                        if self.history.count > 60 { self.history.removeFirst(self.history.count - 60) }
                    }
                    if let top {
                        self.topApps = top.cpu.prefix(3).map { (name: $0.name, cpu: $0.value) }
                        self.topCPU = top.cpu
                        self.topMemory = top.memory
                    }
                    if let io { self.topDisk = io.map { ProcessUsage(name: $0.name, value: $0.rate) } }
                    if let volumes, volumes != self.volumes { self.volumes = volumes }
                }
            }
        }
    }
}

/// 占用最多的进程：用系统自带的 ps 读一次（不需要权限），按应用名合并。
enum TopProcesses {
    /// CPU（0–1，占整机）与内存（字节）两份排行。
    static func read(limit: Int = 3) -> (cpu: [ProcessUsage], memory: [ProcessUsage]) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/ps")
        process.arguments = ["-Aceo", "pcpu=,rss=,comm="]
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        do { try process.run() } catch { return ([], []) }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return parse(String(decoding: data, as: UTF8.self), cores: Double(ProcessInfo.processInfo.activeProcessorCount), limit: limit)
    }

    static func parse(_ text: String, cores: Double, limit: Int) -> (cpu: [ProcessUsage], memory: [ProcessUsage]) {
        var cpu: [String: Double] = [:]
        var memory: [String: Double] = [:]
        for line in text.split(separator: "\n") {
            let fields = line.split(separator: " ", maxSplits: 2, omittingEmptySubsequences: true)
            guard fields.count == 3, let pcpu = Double(fields[0]), let rss = Double(fields[1]) else { continue }
            var name = fields[2].trimmingCharacters(in: .whitespaces)
            // 浏览器、Electron 应用的辅助进程（如 Helper (Renderer)/(GPU)/(Aperitif)）合并到主程序名下。
            if let range = name.range(of: " Helper") {
                name = String(name[..<range.lowerBound])
            }
            if name == "ps" || name.isEmpty { continue }
            cpu[name, default: 0] += pcpu
            memory[name, default: 0] += rss * 1024
        }
        let cpuList = cpu.sorted { $0.value > $1.value }
            .prefix(limit)
            .filter { $0.value >= 1 }
            // ps 的 %CPU 按单核百分数计算（如 120 表示 1.2 核），除以核心数与 100 换算成 0–1 的整机比例。
            .map { ProcessUsage(name: $0.key, value: min(max($0.value / (max(cores, 1) * 100.0), 0), 1)) }
        let memoryList = memory.sorted { $0.value > $1.value }
            .prefix(limit)
            .map { ProcessUsage(name: $0.key, value: $0.value) }
        return (Array(cpuList), Array(memoryList))
    }
}
