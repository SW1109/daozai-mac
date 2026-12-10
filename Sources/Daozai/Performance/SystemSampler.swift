import Darwin
import Foundation
import IOKit

/// 一次系统采样的结果。速率单位：字节/秒。
struct SystemSample: Equatable, Sendable {
    var cpu: Double
    /// 每个逻辑核心的占用（0–1），性能核在前。
    var cores: [Double]
    var memoryUsed: UInt64
    var memoryTotal: UInt64
    /// 内存压力：正常 / 警告 / 严重，和「活动监视器」一致。
    var memoryPressure: MemoryPressure
    var swapUsed: UInt64
    var download: Double
    var upload: Double
    var diskRead: Double
    var diskWrite: Double
    var at: Date

    // 详情页用的补充读数（和岛仔 performance.rs 的 Reading 对应）。
    /// CPU 时间里用户态、内核态各占多少（0–1，相对全部核心）。
    var cpuUser: Double = 0
    var cpuSystem: Double = 0
    /// 最近 1 / 5 / 15 分钟的平均负载。
    var load: [Double] = []
    /// 内存构成（字节）：App、联动（内核常驻）、被压缩、文件缓存、空闲。
    var memoryApp: UInt64 = 0
    var memoryWired: UInt64 = 0
    var memoryCompressed: UInt64 = 0
    var memoryCached: UInt64 = 0
    var memoryFree: UInt64 = 0
    /// 磁盘活动时间（0–1）：读写所花时间占这一秒的比例。
    var diskActive: Double?
    /// 每秒读写次数。
    var diskReadOps: Double = 0
    var diskWriteOps: Double = 0
    /// 当前主要网卡：名称与链路速率（比特/秒）。
    var interfaceName: String = ""
    var linkSpeed: UInt64 = 0
    /// 显卡（IOAccelerator）利用率与显存统计（0–1，字节）。
    var gpu: Double? = nil
    var gpuRenderer: Double? = nil
    var gpuTiler: Double? = nil
    var gpuMemoryUsed: UInt64? = nil
    var gpuMemoryAlloc: UInt64? = nil

    var memoryFraction: Double { memoryTotal > 0 ? Double(memoryUsed) / Double(memoryTotal) : 0 }
}

enum MemoryPressure: Int, Sendable {
    case normal = 1, warning = 2, critical = 4

    var label: String {
        switch self {
        case .normal: return "正常"
        case .warning: return "偏高"
        case .critical: return "紧张"
        }
    }
}

/// 读取 CPU、内存、网络、磁盘。全部是系统公开接口，不需要任何权限，也不需要管理员身份。
///
/// CPU 与网络、磁盘都是累计计数，两次采样相减再除以间隔才是占用率 / 速率，所以第一次采样只建立基准。
final class SystemSampler: @unchecked Sendable {
    private var previousTicks: [[UInt32]] = []
    private var previousNet: (rx: UInt64, tx: UInt64)?
    private var previousDisk: DiskCounters?
    private var previousCPU: (user: Double, system: Double, total: Double)?
    private var previousIO: [Int32: UInt64] = [:]
    private var previousIOAt: Date?
    private var previousAt: Date?

    func sample() -> SystemSample? {
        let now = Date()
        let first = previousAt == nil
        let interval = previousAt.map { now.timeIntervalSince($0) } ?? 0
        defer { previousAt = now }

        let (cpu, cores, split) = cpuUsage()
        let memory = Self.memory()
        let net = Self.networkBytes()
        let disk = Self.diskBytes()

        var download = 0.0, upload = 0.0, read = 0.0, write = 0.0
        var readOps = 0.0, writeOps = 0.0
        var active: Double?
        if interval > 0.2 {
            if let previousNet, let net {
                download = Double(net.rx &- previousNet.rx) / interval
                upload = Double(net.tx &- previousNet.tx) / interval
            }
            if let previousDisk, let disk {
                read = Double(disk.read &- previousDisk.read) / interval
                write = Double(disk.write &- previousDisk.write) / interval
                readOps = Double(disk.readOps &- previousDisk.readOps) / interval
                writeOps = Double(disk.writeOps &- previousDisk.writeOps) / interval
                if disk.drives > 0 {
                    let busy = Double(disk.busyNanos &- previousDisk.busyNanos) / 1e9
                    active = min(max(busy / interval / Double(disk.drives), 0), 1)
                }
            }
        }
        // 计数器回绕或网卡重置时会得到离谱的数，丢掉这一次。
        let sane: (Double) -> Double = { $0 >= 0 && $0 < 1e11 ? $0 : 0 }
        previousNet = net
        previousDisk = disk
        // 第一次只建立基准，没有可比的数据。
        guard !first else { return nil }

        let breakdown = Self.memoryBreakdown()
        let link = Self.primaryLink()
        var loads = [Double](repeating: 0, count: 3)
        let loadCount = getloadavg(&loads, 3)
        var sample = SystemSample(
            cpu: cpu,
            cores: cores,
            memoryUsed: memory.used,
            memoryTotal: memory.total,
            memoryPressure: Self.pressure(),
            swapUsed: Self.swapUsed(),
            download: sane(download),
            upload: sane(upload),
            diskRead: sane(read),
            diskWrite: sane(write),
            at: now
        )
        sample.cpuUser = split.user
        sample.cpuSystem = split.system
        sample.load = loadCount > 0 ? Array(loads.prefix(Int(loadCount))) : []
        sample.memoryApp = breakdown.app
        sample.memoryWired = breakdown.wired
        sample.memoryCompressed = breakdown.compressed
        sample.memoryCached = breakdown.cached
        sample.memoryFree = breakdown.free
        sample.diskActive = active
        sample.diskReadOps = readOps >= 0 && readOps < 1e7 ? readOps : 0
        sample.diskWriteOps = writeOps >= 0 && writeOps < 1e7 ? writeOps : 0
        sample.interfaceName = link.name
        sample.linkSpeed = link.speed
        if let gpu = Self.gpuStats() {
            sample.gpu = gpu.utilization
            sample.gpuRenderer = gpu.rendererUtilization
            sample.gpuTiler = gpu.tilerUtilization
            sample.gpuMemoryUsed = gpu.memoryUsed
            sample.gpuMemoryAlloc = gpu.memoryAlloc
        }
        return sample
    }

    // MARK: - GPU（IOAccelerator 免权限采样）

    struct GPUStats: Equatable, Sendable {
        var utilization: Double
        var rendererUtilization: Double?
        var tilerUtilization: Double?
        var memoryUsed: UInt64?
        var memoryAlloc: UInt64?
    }

    static func parseGPUStats(_ dict: [String: Any]) -> GPUStats? {
        func percentRatio(_ key: String) -> Double? {
            guard let num = dict[key] as? NSNumber else { return nil }
            let val = num.doubleValue
            guard val.isFinite, (0...100).contains(val) else { return nil }
            return val / 100.0
        }
        func bytes(_ key: String) -> UInt64? {
            guard let num = dict[key] as? NSNumber else { return nil }
            let val = num.int64Value
            return val >= 0 ? UInt64(val) : nil
        }
        let device = percentRatio("Device Utilization %")
        let renderer = percentRatio("Renderer Utilization %")
        let tiler = percentRatio("Tiler Utilization %")
        let usedMem = bytes("In use system memory")
        let allocMem = bytes("Alloc system memory")
        guard let primary = device ?? renderer else { return nil }
        return GPUStats(
            utilization: primary,
            rendererUtilization: renderer,
            tilerUtilization: tiler,
            memoryUsed: usedMem,
            memoryAlloc: allocMem
        )
    }

    static func gpuStats() -> GPUStats? {
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOAccelerator"), &iterator) == KERN_SUCCESS else {
            return nil
        }
        defer { IOObjectRelease(iterator) }
        var best: GPUStats?
        var service = IOIteratorNext(iterator)
        while service != 0 {
            defer {
                IOObjectRelease(service)
                service = IOIteratorNext(iterator)
            }
            guard let stats = IORegistryEntryCreateCFProperty(service, "PerformanceStatistics" as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() as? [String: Any],
                  let parsed = parseGPUStats(stats) else { continue }
            if best == nil || parsed.utilization > (best?.utilization ?? -1) {
                best = parsed
            }
        }
        return best
    }

    // MARK: - CPU

    private func cpuUsage() -> (Double, [Double], (user: Double, system: Double)) {
        var count: natural_t = 0
        var info: processor_info_array_t?
        var infoCount: mach_msg_type_number_t = 0
        guard host_processor_info(mach_host_self(), PROCESSOR_CPU_LOAD_INFO, &count, &info, &infoCount) == KERN_SUCCESS,
              let info else { return (0, [], (0, 0)) }
        defer {
            vm_deallocate(mach_task_self_, vm_address_t(UInt(bitPattern: info)), vm_size_t(Int(infoCount) * MemoryLayout<integer_t>.stride))
        }

        let states = Int(CPU_STATE_MAX)
        var ticks: [[UInt32]] = []
        ticks.reserveCapacity(Int(count))
        for core in 0..<Int(count) {
            var row: [UInt32] = []
            for state in 0..<states {
                row.append(UInt32(bitPattern: info[core * states + state]))
            }
            ticks.append(row)
        }
        defer { previousTicks = ticks }
        guard previousTicks.count == ticks.count else { return (0, Array(repeating: 0, count: ticks.count), (0, 0)) }

        var busyAll = 0.0, totalAll = 0.0, userAll = 0.0, systemAll = 0.0
        var cores: [Double] = []
        for (now, before) in zip(ticks, previousTicks) {
            let delta = (0..<states).map { Double(now[$0] &- before[$0]) }
            let idle = delta[Int(CPU_STATE_IDLE)]
            let total = delta.reduce(0, +)
            let busy = total - idle
            busyAll += busy
            totalAll += total
            userAll += delta[Int(CPU_STATE_USER)] + delta[Int(CPU_STATE_NICE)]
            systemAll += delta[Int(CPU_STATE_SYSTEM)]
            cores.append(total > 0 ? busy / total : 0)
        }
        guard totalAll > 0 else { return (0, cores, (0, 0)) }
        return (busyAll / totalAll, cores, (userAll / totalAll, systemAll / totalAll))
    }

    // MARK: - 内存

    /// 已用 = App 内存 + 联动内存 + 被压缩，与「活动监视器」的「已使用内存」口径一致。
    static func memory() -> (used: UInt64, total: UInt64) {
        let total = ProcessInfo.processInfo.physicalMemory
        var stats = vm_statistics64()
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64>.stride / MemoryLayout<integer_t>.stride)
        let result = withUnsafeMutablePointer(to: &stats) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics64(mach_host_self(), HOST_VM_INFO64, $0, &count)
            }
        }
        guard result == KERN_SUCCESS else { return (0, total) }
        var pageSize: vm_size_t = 0
        host_page_size(mach_host_self(), &pageSize)
        let page = UInt64(pageSize)
        let app = UInt64(stats.internal_page_count) &- UInt64(stats.purgeable_count)
        let used = (app + UInt64(stats.wire_count) + UInt64(stats.compressor_page_count)) * page
        return (min(used, total), total)
    }

    /// 内存构成，和「活动监视器」的内存页一致：App 内存、联动内存、被压缩、缓存的文件、空闲。
    static func memoryBreakdown() -> (app: UInt64, wired: UInt64, compressed: UInt64, cached: UInt64, free: UInt64) {
        let total = ProcessInfo.processInfo.physicalMemory
        var stats = vm_statistics64()
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64>.stride / MemoryLayout<integer_t>.stride)
        let result = withUnsafeMutablePointer(to: &stats) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics64(mach_host_self(), HOST_VM_INFO64, $0, &count)
            }
        }
        guard result == KERN_SUCCESS else { return (0, 0, 0, 0, 0) }
        var pageSize: vm_size_t = 0
        host_page_size(mach_host_self(), &pageSize)
        let page = UInt64(pageSize)
        let app = (UInt64(stats.internal_page_count) &- UInt64(stats.purgeable_count)) * page
        let wired = UInt64(stats.wire_count) * page
        let compressed = UInt64(stats.compressor_page_count) * page
        let cached = (UInt64(stats.external_page_count) + UInt64(stats.purgeable_count)) * page
        let used = app + wired + compressed + cached
        let free = total > used ? total - used : 0
        return (app, wired, compressed, cached, free)
    }

    static func pressure() -> MemoryPressure {
        var level: Int32 = 1
        var size = MemoryLayout<Int32>.size
        guard sysctlbyname("kern.memorystatus_vm_pressure_level", &level, &size, nil, 0) == 0 else { return .normal }
        return MemoryPressure(rawValue: Int(level)) ?? .normal
    }

    static func swapUsed() -> UInt64 {
        var usage = xsw_usage()
        var size = MemoryLayout<xsw_usage>.size
        guard sysctlbyname("vm.swapusage", &usage, &size, nil, 0) == 0 else { return 0 }
        return usage.xsu_used
    }

    // MARK: - 网络

    /// 所有物理网卡（en*）收发字节合计。不含回环、虚拟网卡（utun 是 VPN 隧道，流量会和物理网卡重复计算）。
    static func networkBytes() -> (rx: UInt64, tx: UInt64)? {
        var head: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&head) == 0, let first = head else { return nil }
        defer { freeifaddrs(head) }
        var rx: UInt64 = 0, tx: UInt64 = 0
        var cursor: UnsafeMutablePointer<ifaddrs>? = first
        while let entry = cursor {
            defer { cursor = entry.pointee.ifa_next }
            guard let address = entry.pointee.ifa_addr, address.pointee.sa_family == UInt8(AF_LINK),
                  let data = entry.pointee.ifa_data else { continue }
            let name = String(cString: entry.pointee.ifa_name)
            guard name.hasPrefix("en") else { continue }
            let stats = data.assumingMemoryBound(to: if_data.self).pointee
            rx += UInt64(stats.ifi_ibytes)
            tx += UInt64(stats.ifi_obytes)
        }
        return (rx, tx)
    }

    /// 当前流量最大、正在工作的物理网卡，以及它报告的链路速率。
    static func primaryLink() -> (name: String, speed: UInt64) {
        var head: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&head) == 0, let first = head else { return ("", 0) }
        defer { freeifaddrs(head) }
        var best: (name: String, speed: UInt64, bytes: UInt64) = ("", 0, 0)
        var cursor: UnsafeMutablePointer<ifaddrs>? = first
        while let entry = cursor {
            defer { cursor = entry.pointee.ifa_next }
            guard let address = entry.pointee.ifa_addr, address.pointee.sa_family == UInt8(AF_LINK),
                  let data = entry.pointee.ifa_data else { continue }
            let flags = Int32(truncatingIfNeeded: entry.pointee.ifa_flags)
            guard flags & IFF_UP != 0, flags & IFF_RUNNING != 0 else { continue }
            let name = String(cString: entry.pointee.ifa_name)
            guard name.hasPrefix("en") else { continue }
            let stats = data.assumingMemoryBound(to: if_data.self).pointee
            let bytes = UInt64(stats.ifi_ibytes) + UInt64(stats.ifi_obytes)
            if best.name.isEmpty || bytes > best.bytes {
                best = (name, UInt64(stats.ifi_baudrate), bytes)
            }
        }
        return (best.name, best.speed)
    }

    // MARK: - 磁盘

    struct DiskCounters {
        var read: UInt64 = 0
        var write: UInt64 = 0
        var readOps: UInt64 = 0
        var writeOps: UInt64 = 0
        /// 读写累计花费的时间（纳秒）。
        var busyNanos: UInt64 = 0
        var drives = 0
    }

    /// 所有磁盘的累计读写字节、次数和时间（IOKit 的块存储驱动统计）。
    static func diskBytes() -> DiskCounters? {
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOBlockStorageDriver"), &iterator) == KERN_SUCCESS else { return nil }
        defer { IOObjectRelease(iterator) }
        var counters = DiskCounters()
        var service = IOIteratorNext(iterator)
        while service != 0 {
            if let properties = IORegistryEntryCreateCFProperty(service, "Statistics" as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() as? [String: Any] {
                func value(_ key: String) -> UInt64 { (properties[key] as? NSNumber)?.uint64Value ?? 0 }
                counters.read &+= value("Bytes (Read)")
                counters.write &+= value("Bytes (Write)")
                counters.readOps &+= value("Operations (Read)")
                counters.writeOps &+= value("Operations (Write)")
                counters.busyNanos &+= value("Total Time (Read)") &+ value("Total Time (Write)")
                counters.drives += 1
            }
            IOObjectRelease(service)
            service = IOIteratorNext(iterator)
        }
        return counters
    }

    /// 本机的磁盘分区（容量）。
    struct Volume: Equatable, Identifiable, Sendable {
        var name: String
        var path: String
        var used: UInt64
        var total: UInt64
        var isInternal: Bool
        var id: String { path }
        var fraction: Double { total > 0 ? Double(used) / Double(total) : 0 }
    }

    static func volumes() -> [Volume] {
        let keys: [URLResourceKey] = [.volumeNameKey, .volumeTotalCapacityKey, .volumeAvailableCapacityForImportantUsageKey,
                                      .volumeAvailableCapacityKey, .volumeIsLocalKey, .volumeIsBrowsableKey, .volumeIsInternalKey]
        let urls = FileManager.default.mountedVolumeURLs(includingResourceValuesForKeys: keys, options: [.skipHiddenVolumes]) ?? []
        var result: [Volume] = []
        for url in urls {
            guard let values = try? url.resourceValues(forKeys: Set(keys)),
                  values.volumeIsLocal ?? true, values.volumeIsBrowsable ?? true,
                  let total = values.volumeTotalCapacity, total > 0 else { continue }
            let free = values.volumeAvailableCapacityForImportantUsage.map { UInt64(max($0, 0)) }
                ?? UInt64(max(values.volumeAvailableCapacity ?? 0, 0))
            let totalBytes = UInt64(total)
            result.append(Volume(name: values.volumeName ?? url.lastPathComponent, path: url.path,
                                 used: totalBytes > free ? totalBytes - free : 0, total: totalBytes,
                                 isInternal: values.volumeIsInternal ?? false))
        }
        // 系统盘在前。
        return result.sorted { ($0.path == "/" ? 0 : 1, $0.name) < ($1.path == "/" ? 0 : 1, $1.name) }
    }

    /// 最近一段时间读写最多的程序（字节/秒，按程序名合并）。只看得到当前用户自己的程序，系统进程不计。
    func processIO(limit: Int = 4) -> [(name: String, rate: Double)] {
        let now = Date()
        let interval = previousIOAt.map { now.timeIntervalSince($0) } ?? 0
        previousIOAt = now
        let count = proc_listallpids(nil, 0)
        guard count > 0 else { return [] }
        var pids = [Int32](repeating: 0, count: Int(count) + 32)
        let filled = proc_listallpids(&pids, Int32(pids.count * MemoryLayout<Int32>.size))
        guard filled > 0 else { return [] }
        var current: [Int32: UInt64] = [:]
        var totals: [String: Double] = [:]
        var nameBuffer = [CChar](repeating: 0, count: 256)
        for pid in pids.prefix(Int(filled)) where pid > 0 {
            var info = rusage_info_v2()
            let ok = withUnsafeMutablePointer(to: &info) { pointer in
                pointer.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(pid, RUSAGE_INFO_V2, $0) }
            }
            guard ok == 0 else { continue }
            let bytes = info.ri_diskio_bytesread &+ info.ri_diskio_byteswritten
            current[pid] = bytes
            guard interval > 0.2, let before = previousIO[pid], bytes > before else { continue }
            guard proc_name(pid, &nameBuffer, UInt32(nameBuffer.count)) > 0 else { continue }
            var name = String(cString: nameBuffer)
            if let range = name.range(of: " Helper") { name = String(name[..<range.lowerBound]) }
            totals[name, default: 0] += Double(bytes - before) / interval
        }
        previousIO = current
        return totals.sorted { $0.value > $1.value }.prefix(limit).filter { $0.value >= 1024 }.map { (name: $0.key, rate: $0.value) }
    }
}

/// 字节数、速率的中文短格式。
enum ByteFormat {
    private static let kb = 1024.0
    private static let mb = 1_048_576.0
    private static let gb = 1_073_741_824.0
    private static let tb = 1_099_511_627_776.0

    static func size(_ bytes: UInt64) -> String {
        let value = Double(bytes)
        if value >= tb { return String(format: "%.1f TB", value / tb) }
        if value >= gb { return String(format: value >= 10 * gb ? "%.0f GB" : "%.1f GB", value / gb) }
        if value >= mb { return String(format: "%.0f MB", value / mb) }
        return String(format: "%.0f KB", value / kb)
    }

    static func rate(_ bytesPerSecond: Double) -> String {
        let value = max(0, bytesPerSecond)
        if value >= gb { return String(format: "%.1f GB/s", value / gb) }
        if value >= mb { return String(format: value >= 100 * mb ? "%.0f MB/s" : "%.1f MB/s", value / mb) }
        if value >= kb { return String(format: "%.0f KB/s", value / kb) }
        return String(format: "%.0f B/s", value)
    }

    /// 供收起状态翅膀使用的超紧凑网速格式（例如 12.3M / 840K）。
    static func compactRate(_ bytesPerSecond: Double) -> String {
        let value = max(0, bytesPerSecond)
        if value >= gb { return String(format: "%.1fG", value / gb) }
        if value >= mb { return String(format: value >= 10 * mb ? "%.0fM" : "%.1fM", value / mb) }
        if value >= kb { return String(format: "%.0fK", value / kb) }
        return "\(Int(value.rounded()))B"
    }
}
