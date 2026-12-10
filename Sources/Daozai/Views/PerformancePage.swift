import SwiftUI

/// 展开后的「性能」页：上面六个页签（总览、CPU、GPU、内存、磁盘、网络，带读数和迷你曲线），下面是对应内容。
/// 版式参考岛仔 performance_ui.rs：详情页左边一个大环和几行读数，右边是一分钟曲线、构成和程序排行。
struct PerformancePage: View {
    @ObservedObject var performance: PerformanceService

    static let cpuColor = Color(red: 0.35, green: 0.85, blue: 0.55)
    static let gpuColor = Color(red: 0.96, green: 0.48, blue: 0.58)
    static let memoryColor = Color(red: 0.38, green: 0.62, blue: 1.0)
    static let diskColor = Color(red: 1.0, green: 0.66, blue: 0.3)
    static let networkColor = Color(red: 0.72, green: 0.5, blue: 1.0)

    static func color(_ view: PerformanceView) -> Color {
        switch view {
        case .overview, .cpu: return cpuColor
        case .gpu: return gpuColor
        case .memory: return memoryColor
        case .disk: return diskColor
        case .network: return networkColor
        }
    }

    var body: some View {
        if let sample = performance.latest {
            VStack(spacing: 7) {
                PerformanceTabs(performance: performance, sample: sample)
                ZStack {
                    switch performance.view {
                    case .overview: overview(sample)
                    case .cpu: CPUDetail(performance: performance, sample: sample)
                    case .gpu: GPUDetail(performance: performance, sample: sample)
                    case .memory: MemoryDetail(performance: performance, sample: sample)
                    case .disk: DiskDetail(performance: performance, sample: sample)
                    case .network: NetworkDetail(performance: performance, sample: sample)
                    }
                }
                .id(performance.view)
                .transition(.opacity.combined(with: .offset(y: 6)))
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            }
            .animation(Motion.page, value: performance.view)
        } else {
            VStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text("正在统计…")
                    .font(.system(size: 12))
                    .foregroundStyle(Color.ink.opacity(0.6))
            }
        }
    }

    // MARK: 总览

    private func overview(_ sample: SystemSample) -> some View {
        VStack(spacing: 7) {
            HStack(spacing: 7) {
                card(.cpu) {
                    gauge("CPU", value: sample.cpu, detail: topLine, series: performance.history.map { $0.cpu }, color: Self.cpuColor)
                }
                .help(topHelp)
                card(.memory) {
                    gauge("内存", value: sample.memoryFraction, detail: memoryDetail(sample),
                          series: performance.history.map { $0.memoryFraction },
                          color: sample.memoryPressure == .normal ? Self.memoryColor : (sample.memoryPressure == .warning ? .orange : .red))
                }
            }
            HStack(spacing: 7) {
                card(.network) {
                    rates("网络", "arrow.down", sample.download, "arrow.up", sample.upload,
                          series: performance.history.map { $0.download + $0.upload }, color: Self.networkColor)
                }
                card(.disk) {
                    rates("磁盘", "arrow.down.doc", sample.diskRead, "arrow.up.doc", sample.diskWrite,
                          series: performance.history.map { $0.diskRead + $0.diskWrite }, color: Self.diskColor)
                }
            }
            HStack(spacing: 8) {
                CoreStrip(cores: sample.cores)
                    .frame(height: 12)
                if let gpu = sample.gpu {
                    Button {
                        withAnimation(Motion.page) { performance.view = .gpu }
                    } label: {
                        HStack(spacing: 5) {
                            Circle().fill(Self.gpuColor).frame(width: 5, height: 5)
                            Text("GPU")
                                .font(.system(size: 9.5, weight: .semibold))
                                .foregroundStyle(Color.ink.opacity(0.6))
                            Text(percent(gpu))
                                .font(.system(size: 10, weight: .bold, design: .rounded))
                                .monospacedDigit()
                            if let mem = sample.gpuMemoryUsed {
                                Text(ByteFormat.size(mem))
                                    .font(.system(size: 9))
                                    .monospacedDigit()
                                    .foregroundStyle(Color.ink.opacity(0.5))
                            }
                        }
                        .padding(.horizontal, 8)
                        .frame(height: 18)
                        .background(Capsule().fill(Color.ink.opacity(0.07)))
                    }
                    .buttonStyle(PressScaleStyle())
                    .fixedSize()
                    .help("点按查看 GPU 利用率与显存详情")
                }
            }
        }
    }

    /// 总览卡片：悬停时浮起并描上主色，点击进入详情。
    private func card<Content: View>(_ view: PerformanceView, @ViewBuilder content: () -> Content) -> some View {
        Button {
            withAnimation(Motion.page) { performance.view = view }
        } label: {
            content()
                .padding(.horizontal, 8)
                .padding(.vertical, 6)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Color.ink.opacity(0.06)))
                .contentShape(Rectangle())
        }
        .buttonStyle(PerformanceCardStyle(color: Self.color(view)))
    }

    private var topLine: String {
        guard !performance.topApps.isEmpty else { return "点按查看详情" }
        return performance.topApps.prefix(2)
            .map { "\($0.name) \(Int(($0.cpu * 100).rounded()))%" }
            .joined(separator: " · ")
    }

    private var topHelp: String {
        guard !performance.topApps.isEmpty else { return "暂无高占用进程" }
        return "CPU 占用前三：" + performance.topApps
            .map { "\($0.name) \(Int(($0.cpu * 100).rounded()))%" }
            .joined(separator: "、")
    }

    private func memoryDetail(_ sample: SystemSample) -> String {
        var text = "\(ByteFormat.size(sample.memoryUsed))/\(ByteFormat.size(sample.memoryTotal)) · 压力\(sample.memoryPressure.label)"
        if sample.swapUsed > 10 * 1_048_576 {
            text += " · 交换 \(ByteFormat.size(sample.swapUsed))"
        }
        return text
    }

    private func gauge(_ title: String, value: Double, detail: String, series: [Double], color: Color) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(alignment: .firstTextBaseline) {
                Text(title)
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(Color.ink.opacity(0.55))
                Spacer(minLength: 0)
                Text("\(Int((value * 100).rounded()))%")
                    .font(.system(size: 14, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .contentTransition(.numericText())
                    .animation(.easeOut(duration: 0.3), value: Int((value * 100).rounded()))
            }
            Sparkline(values: series, maximum: 1, color: color)
                .frame(height: 15)
            Text(detail)
                .font(.system(size: 9, weight: .medium))
                .foregroundStyle(Color.ink.opacity(0.5))
                .lineLimit(1)
        }
        .foregroundStyle(Color.ink)
    }

    private func rates(_ title: String, _ downSymbol: String, _ down: Double, _ upSymbol: String, _ up: Double, series: [Double], color: Color) -> some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(Color.ink.opacity(0.55))
                Label(ByteFormat.rate(down), systemImage: downSymbol)
                Label(ByteFormat.rate(up), systemImage: upSymbol)
            }
            .font(.system(size: 10, weight: .semibold))
            .monospacedDigit()
            .labelStyle(.titleAndIcon)
            .fixedSize()
            Sparkline(values: series, maximum: nil, color: color)
                .frame(height: 26)
        }
        .foregroundStyle(Color.ink)
    }
}

/// 总览卡片的按压和悬停样式。
private struct PerformanceCardStyle: ButtonStyle {
    let color: Color

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .overlay(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .strokeBorder(color.opacity(configuration.isPressed ? 0.6 : 0.14), lineWidth: 1)
            )
            .scaleEffect(configuration.isPressed ? 0.98 : 1)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

// MARK: - 页签

private struct PerformanceTabs: View {
    @ObservedObject var performance: PerformanceService
    let sample: SystemSample

    var body: some View {
        HStack(spacing: 4) {
            ForEach(PerformanceView.allCases) { view in
                tab(view)
            }
        }
    }

    private func tab(_ view: PerformanceView) -> some View {
        let selected = performance.view == view
        let color = PerformancePage.color(view)
        return Button {
            withAnimation(Motion.page) { performance.view = view }
        } label: {
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 4) {
                    if view != .overview {
                        Circle().fill(color).frame(width: 4.5, height: 4.5)
                    }
                    Text(view.label)
                        .font(.system(size: 9.5, weight: .semibold))
                        .foregroundStyle(Color.ink.opacity(selected ? 0.95 : 0.55))
                }
                if view != .overview {
                    Text(value(view))
                        .font(.system(size: 10.5, weight: .bold, design: .rounded))
                        .monospacedDigit()
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                        .foregroundStyle(Color.ink.opacity(selected ? 1 : 0.8))
                }
            }
            .padding(.horizontal, 5)
            .frame(maxWidth: .infinity, minHeight: 28, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(Color.ink.opacity(selected ? 0.13 : 0.04))
            )
            .overlay(alignment: .bottom) {
                if selected {
                    Capsule().fill(color.opacity(0.8)).frame(height: 1.5).padding(.horizontal, 10)
                        .transition(.opacity)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(PressScaleStyle())
    }

    private func value(_ view: PerformanceView) -> String {
        switch view {
        case .overview: return ""
        case .cpu: return "\(Int((sample.cpu * 100).rounded()))%"
        case .gpu: return percent(sample.gpu)
        case .memory: return "\(Int((sample.memoryFraction * 100).rounded()))%"
        case .disk: return ByteFormat.rate(sample.diskRead + sample.diskWrite)
        case .network: return ByteFormat.rate(sample.download)
        }
    }
}

// MARK: - 详情页的零件

/// 左列的大环：环表示占用，中心是数字和一行小字。
private struct PerfRing: View {
    let value: Double?
    let big: String
    let unit: String
    let color: Color

    var body: some View {
        ZStack {
            Circle().stroke(Color.ink.opacity(0.1), lineWidth: 6)
            Circle()
                .trim(from: 0, to: CGFloat(min(max(value ?? 0, 0), 1)))
                .stroke(AngularGradient(colors: [color.opacity(0.65), color], center: .center),
                        style: StrokeStyle(lineWidth: 6, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .animation(.spring(response: 0.6, dampingFraction: 0.85), value: value ?? 0)
            VStack(spacing: 0) {
                Text(big)
                    .font(.system(size: big.count > 4 ? 13 : 17, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .contentTransition(.numericText())
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                Text(unit)
                    .font(.system(size: 8.5))
                    .foregroundStyle(Color.ink.opacity(0.5))
                    .lineLimit(1)
            }
            .padding(.horizontal, 8)
        }
        .frame(width: 66, height: 66)
        .animation(.easeOut(duration: 0.3), value: big)
    }
}

/// 左列大环下面的读数。
private struct PerfRows: View {
    let rows: [(String, String)]

    var body: some View {
        VStack(spacing: 3) {
            ForEach(rows.indices, id: \.self) { index in
                HStack {
                    Text(rows[index].0)
                        .font(.system(size: 9.5))
                        .foregroundStyle(Color.ink.opacity(0.5))
                    Spacer(minLength: 4)
                    Text(rows[index].1)
                        .font(.system(size: 10, weight: .bold))
                        .monospacedDigit()
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                }
            }
        }
    }
}

/// 右列小节标题：左边名称，右边补充说明。
private struct PerfSection: View {
    let title: String
    var note: String = ""

    var body: some View {
        HStack {
            Text(title)
                .font(.system(size: 9.5, weight: .semibold))
                .foregroundStyle(Color.ink.opacity(0.55))
            Spacer()
            if !note.isEmpty {
                Text(note)
                    .font(.system(size: 9))
                    .foregroundStyle(Color.ink.opacity(0.35))
                    .lineLimit(1)
            }
        }
    }
}

/// 详情页的基本版式：左边环和读数，右边可以滚动的内容。
private struct PerfDetailLayout<Right: View>: View {
    let ring: PerfRing
    let rows: [(String, String)]
    let right: Right

    init(ring: PerfRing, rows: [(String, String)], @ViewBuilder right: () -> Right) {
        self.ring = ring
        self.rows = rows
        self.right = right()
    }

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(spacing: 6) {
                ring
                PerfRows(rows: rows)
            }
            .frame(width: 112)
            Rectangle().fill(Color.ink.opacity(0.08)).frame(width: 1)
            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 5) { right }
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .foregroundStyle(Color.ink)
    }
}

/// 上下镜像的曲线：上面一条（读取 / 下载），下面一条（写入 / 上传），同一刻度。
private struct MirrorChart: View {
    let up: [Double]
    let down: [Double]
    let color: Color

    var body: some View {
        let top = max(up.max() ?? 0, down.max() ?? 0, 1)
        VStack(spacing: 1) {
            Sparkline(values: up, maximum: top, color: color)
            Rectangle().fill(Color.ink.opacity(0.12)).frame(height: 0.5)
            Sparkline(values: down, maximum: top, color: color.opacity(0.6))
                .scaleEffect(x: 1, y: -1)
        }
    }
}

/// 分段的横条（内存构成、分区占用）。
private struct UsageBar: View {
    let segments: [(Double, Color)]
    var height: CGFloat = 8

    var body: some View {
        GeometryReader { proxy in
            HStack(spacing: 1) {
                ForEach(segments.indices, id: \.self) { index in
                    let fraction = min(max(segments[index].0, 0), 1)
                    if fraction > 0.002 {
                        Rectangle().fill(segments[index].1)
                            .frame(width: max(1, (proxy.size.width - CGFloat(segments.count)) * CGFloat(fraction)))
                    }
                }
                Spacer(minLength: 0)
            }
            .background(Color.ink.opacity(0.08))
            .clipShape(Capsule())
            .animation(.spring(response: 0.5, dampingFraction: 0.85), value: segments.map { $0.0 })
        }
        .frame(height: height)
    }
}

/// 程序排行：名称 + 一条按占比画的细条 + 数值。
private struct ProcessRows: View {
    let items: [ProcessUsage]
    let color: Color
    let format: (Double) -> String
    var empty = "正在统计…"

    var body: some View {
        if items.isEmpty {
            Text(empty)
                .font(.system(size: 9.5))
                .foregroundStyle(Color.ink.opacity(0.4))
        } else {
            let top = max(items.map { $0.value }.max() ?? 1, 1e-9)
            VStack(spacing: 4) {
                ForEach(items) { item in
                    HStack(spacing: 6) {
                        Text(item.name)
                            .font(.system(size: 10, weight: .medium))
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .frame(width: 92, alignment: .leading)
                        GeometryReader { proxy in
                            Capsule().fill(color.opacity(0.75))
                                .frame(width: max(3, proxy.size.width * CGFloat(item.value / top)))
                                .frame(maxHeight: .infinity)
                        }
                        .frame(height: 4)
                        Text(format(item.value))
                            .font(.system(size: 9.5, weight: .bold))
                            .monospacedDigit()
                            .lineLimit(1)
                            .frame(width: 58, alignment: .trailing)
                    }
                    .transition(.opacity)
                }
            }
            .animation(.easeOut(duration: 0.25), value: items)
        }
    }
}

private func percent(_ value: Double?) -> String {
    guard let value else { return "—" }
    return "\(Int((value * 100).rounded()))%"
}

private func uptimeText() -> String {
    let seconds = Int(ProcessInfo.processInfo.systemUptime)
    let days = seconds / 86400, hours = seconds % 86400 / 3600, minutes = seconds % 3600 / 60
    if days > 0 { return "\(days) 天 \(hours) 小时" }
    if hours > 0 { return "\(hours) 小时 \(minutes) 分" }
    return "\(minutes) 分钟"
}

// MARK: - CPU

private struct CPUDetail: View {
    @ObservedObject var performance: PerformanceService
    let sample: SystemSample

    var body: some View {
        let color = PerformancePage.cpuColor
        PerfDetailLayout(
            ring: PerfRing(value: sample.cpu, big: percent(sample.cpu), unit: "\(sample.cores.count) 个核心", color: color),
            rows: [
                ("用户", percent(sample.cpuUser)),
                ("系统", percent(sample.cpuSystem)),
                ("负载", sample.load.first.map { String(format: "%.2f", $0) } ?? "—"),
                ("已运行", uptimeText()),
            ]
        ) {
            PerfSection(title: "最近一分钟", note: "峰值 \(percent(performance.peak { $0.cpu }))")
            Sparkline(values: performance.history.map { $0.cpu }, maximum: 1, color: color)
                .frame(height: 26)
            PerfSection(title: "每个核心", note: "越亮越忙")
            CoreStrip(cores: sample.cores)
                .frame(height: 10)
            PerfSection(title: "占用 CPU 最多的程序")
            ProcessRows(items: performance.topCPU, color: color, format: { percent($0) }, empty: "都很空闲")
        }
    }
}

// MARK: - GPU

private struct GPUDetail: View {
    @ObservedObject var performance: PerformanceService
    let sample: SystemSample

    var body: some View {
        let color = PerformancePage.gpuColor
        if let gpu = sample.gpu {
            let gpuSeries = performance.history.compactMap { $0.gpu }
            let peakGPU = gpuSeries.max() ?? gpu
            let memUsed = sample.gpuMemoryUsed ?? 0
            let memAlloc = max(sample.gpuMemoryAlloc ?? 0, memUsed)
            PerfDetailLayout(
                ring: PerfRing(value: gpu, big: percent(gpu), unit: "GPU 占用", color: color),
                rows: [
                    ("渲染器", percent(sample.gpuRenderer)),
                    ("分块器", percent(sample.gpuTiler)),
                    ("已用显存", sample.gpuMemoryUsed.map { ByteFormat.size($0) } ?? "—"),
                    ("已分配", sample.gpuMemoryAlloc.map { ByteFormat.size($0) } ?? "—"),
                ]
            ) {
                PerfSection(title: "最近一分钟", note: "峰值 \(percent(peakGPU))")
                Sparkline(values: performance.history.map { $0.gpu ?? 0 }, maximum: 1, color: color)
                    .frame(height: 28)
                if memAlloc > 0 {
                    PerfSection(title: "系统共享显存", note: "\(ByteFormat.size(memUsed)) / \(ByteFormat.size(memAlloc))")
                    UsageBar(segments: [
                        (Double(memUsed) / Double(memAlloc), color),
                        (Double(memAlloc - memUsed) / Double(memAlloc), Color.ink.opacity(0.14)),
                    ])
                }
                Text("通过系统 IOKit 图形加速接口实时读取，无需额外权限。")
                    .font(.system(size: 9))
                    .foregroundStyle(Color.ink.opacity(0.4))
                    .padding(.top, 2)
            }
        } else {
            VStack(spacing: 6) {
                Image(systemName: "cpu")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(Color.ink.opacity(0.45))
                Text("当前机型暂未返回 GPU 统计")
                    .font(.system(size: 11.5, weight: .semibold))
                Text("支持搭载 Apple 芯片或汇报 PerformanceStatistics 的设备")
                    .font(.system(size: 10))
                    .foregroundStyle(Color.ink.opacity(0.45))
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}

// MARK: - 内存

private struct MemoryDetail: View {
    @ObservedObject var performance: PerformanceService
    let sample: SystemSample

    var body: some View {
        let color = PerformancePage.memoryColor
        let total = Double(max(sample.memoryTotal, 1))
        let parts: [(String, UInt64, Color)] = [
            ("App", sample.memoryApp, color),
            ("联动", sample.memoryWired, Color(red: 1.0, green: 0.62, blue: 0.3)),
            ("被压缩", sample.memoryCompressed, Color(red: 0.95, green: 0.82, blue: 0.3)),
            ("缓存文件", sample.memoryCached, Color.ink.opacity(0.35)),
        ]
        PerfDetailLayout(
            ring: PerfRing(value: sample.memoryFraction, big: percent(sample.memoryFraction),
                           unit: "压力\(sample.memoryPressure.label)",
                           color: sample.memoryPressure == .normal ? color : (sample.memoryPressure == .warning ? .orange : .red)),
            rows: [
                ("已用", ByteFormat.size(sample.memoryUsed)),
                ("总共", ByteFormat.size(sample.memoryTotal)),
                ("交换", ByteFormat.size(sample.swapUsed)),
                ("可用", ByteFormat.size(sample.memoryFree + sample.memoryCached)),
            ]
        ) {
            PerfSection(title: "构成", note: "和「活动监视器」同一口径")
            UsageBar(segments: parts.map { (Double($0.1) / total, $0.2) })
            HStack(spacing: 8) {
                ForEach(parts.indices, id: \.self) { index in
                    HStack(spacing: 3) {
                        Circle().fill(parts[index].2).frame(width: 5, height: 5)
                        Text("\(parts[index].0) \(ByteFormat.size(parts[index].1))")
                            .font(.system(size: 8.5))
                            .foregroundStyle(Color.ink.opacity(0.6))
                            .lineLimit(1)
                            .fixedSize()
                    }
                }
            }
            PerfSection(title: "最近一分钟", note: "峰值 \(percent(performance.peak { $0.memoryFraction }))")
            Sparkline(values: performance.history.map { $0.memoryFraction }, maximum: 1, color: color)
                .frame(height: 20)
            PerfSection(title: "占用内存最多的程序")
            ProcessRows(items: performance.topMemory, color: color, format: { ByteFormat.size(UInt64($0)) })
        }
    }
}

// MARK: - 磁盘

private struct DiskDetail: View {
    @ObservedObject var performance: PerformanceService
    let sample: SystemSample

    var body: some View {
        let color = PerformancePage.diskColor
        let peak = performance.peak { $0.diskRead + $0.diskWrite }
        PerfDetailLayout(
            ring: PerfRing(value: sample.diskActive, big: percent(sample.diskActive), unit: "活动时间", color: color),
            rows: [
                ("读取", ByteFormat.rate(sample.diskRead)),
                ("写入", ByteFormat.rate(sample.diskWrite)),
                ("每秒次数", "\(Int((sample.diskReadOps + sample.diskWriteOps).rounded()))"),
                ("一分钟峰值", ByteFormat.rate(peak)),
            ]
        ) {
            PerfSection(title: "读取 ↑   写入 ↓", note: "刻度 \(ByteFormat.rate(max(peak, 1)))")
            MirrorChart(up: performance.history.map { $0.diskRead }, down: performance.history.map { $0.diskWrite }, color: color)
                .frame(height: 34)
            PerfSection(title: "本机分区", note: performance.volumes.count > 3 ? "另有 \(performance.volumes.count - 3) 个" : "")
            if performance.volumes.isEmpty {
                Text("正在统计…").font(.system(size: 9.5)).foregroundStyle(Color.ink.opacity(0.4))
            }
            ForEach(performance.volumes.prefix(3)) { volume in
                HStack(spacing: 6) {
                    Image(systemName: volume.isInternal ? "internaldrive" : "externaldrive")
                        .font(.system(size: 9))
                        .foregroundStyle(Color.ink.opacity(0.6))
                    Text(volume.name)
                        .font(.system(size: 10, weight: .semibold))
                        .lineLimit(1)
                        .frame(width: 66, alignment: .leading)
                    UsageBar(segments: [(volume.fraction, volume.fraction >= 0.9 ? Color.red : color)], height: 6)
                    Text("\(ByteFormat.size(volume.used)) / \(ByteFormat.size(volume.total))")
                        .font(.system(size: 9, weight: .bold))
                        .monospacedDigit()
                        .lineLimit(1)
                        .fixedSize()
                }
            }
            PerfSection(title: "读写最多的程序", note: "只统计你自己的程序")
            ProcessRows(items: performance.topDisk, color: color, format: { ByteFormat.rate($0) }, empty: "这会儿没有明显的读写")
        }
    }
}

// MARK: - 网络

private struct NetworkDetail: View {
    @ObservedObject var performance: PerformanceService
    let sample: SystemSample

    var body: some View {
        let color = PerformancePage.networkColor
        // 环是对数刻度的速度表（1 KB/s 到 1 GB/s），平常的几十 KB/s 也看得出起伏。
        let dial = log10(max(sample.download, 1000) / 1000) / 6
        let busy = sample.linkSpeed > 0 ? min(max(sample.download, sample.upload) * 8 / Double(sample.linkSpeed), 1) : nil
        let peak = performance.peak { $0.download }
        PerfDetailLayout(
            ring: PerfRing(value: dial, big: ByteFormat.compactRate(sample.download), unit: "下载", color: color),
            rows: [
                ("上传", ByteFormat.rate(sample.upload)),
                ("网卡", sample.interfaceName.isEmpty ? "—" : sample.interfaceName),
                ("链路", sample.linkSpeed > 0 ? Self.link(sample.linkSpeed) : "—"),
                ("链路占用", percent(busy)),
            ]
        ) {
            PerfSection(title: "下载 ↑   上传 ↓", note: "峰值 \(ByteFormat.rate(peak))")
            MirrorChart(up: performance.history.map { $0.download }, down: performance.history.map { $0.upload }, color: color)
                .frame(height: 50)
            PerfSection(title: "说明")
            Text("只统计物理网卡（Wi-Fi、有线），开 VPN 时不会重复计算。链路速率是网卡报告的协商速率，Wi-Fi 会随信号变化。")
                .font(.system(size: 9))
                .foregroundStyle(Color.ink.opacity(0.45))
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    static func link(_ bits: UInt64) -> String {
        let value = Double(bits)
        if value >= 1e9 { return String(format: value >= 1e10 ? "%.0f Gbps" : "%.1f Gbps", value / 1e9) }
        return String(format: "%.0f Mbps", value / 1e6)
    }
}

/// 最近一分钟的折线。`maximum` 为空时按数据自身的最大值缩放。
struct Sparkline: View {
    let values: [Double]
    let maximum: Double?
    let color: Color

    var body: some View {
        GeometryReader { proxy in
            let top = max(maximum ?? (values.max() ?? 0), 1e-9)
            let size = proxy.size
            let count = max(values.count, 2)
            let step = size.width / CGFloat(59)
            let start = size.width - step * CGFloat(count - 1)
            let points = values.enumerated().map { index, value in
                CGPoint(x: start + step * CGFloat(index), y: size.height * (1 - CGFloat(min(value / top, 1))))
            }
            ZStack {
                if points.count >= 2 {
                    Path { path in
                        path.move(to: CGPoint(x: points[0].x, y: size.height))
                        points.forEach { path.addLine(to: $0) }
                        path.addLine(to: CGPoint(x: points[points.count - 1].x, y: size.height))
                        path.closeSubpath()
                    }
                    .fill(LinearGradient(colors: [color.opacity(0.35), color.opacity(0.02)], startPoint: .top, endPoint: .bottom))
                    Path { path in
                        path.move(to: points[0])
                        points.dropFirst().forEach { path.addLine(to: $0) }
                    }
                    .stroke(color, style: StrokeStyle(lineWidth: 1.3, lineJoin: .round))
                }
            }
        }
    }
}

/// 每个核心一格，颜色深浅表示占用。
struct CoreStrip: View {
    let cores: [Double]

    var body: some View {
        HStack(spacing: 2) {
            ForEach(Array(cores.enumerated()), id: \.offset) { _, value in
                RoundedRectangle(cornerRadius: 2)
                    .fill(Color.green.opacity(0.15 + 0.85 * min(max(value, 0), 1)))
            }
        }
        .help("每格一个 CPU 核心，越亮越忙")
    }
}
