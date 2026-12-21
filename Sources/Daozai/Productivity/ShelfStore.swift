import AppKit
import Combine
import Foundation

/// 置物架：拖到岛上的文件只记位置、不复制文件本身（和岛仔一样，"the shelf remembers where your files live"）。
@MainActor
final class ShelfStore: ObservableObject {
    enum Tab: String { case files, clipboard }

    @Published private(set) var items: [URL] = []
    /// 新放进来的文件（用来做滑入动画）。
    @Published private(set) var recent: Set<URL> = []
    /// 鼠标停在哪个文件上（不保存）。
    @Published var hovered: URL?
    /// 岛上看「文件」还是「剪贴板」（不保存）。
    @Published var tab: Tab = .files
    /// 「清空」点了一次，3 秒内再点才真正清空。
    @Published private(set) var confirmingClear = false
    /// 多选的文件（用于一次性批量拖出到访达、微信、飞书或邮件）。
    @Published var selected: Set<URL> = []
    /// 原生工具箱运行状态与结果提示条。
    @Published var isProcessingTool = false
    @Published var toolNotice: String?
    @Published var toolNoticeIsError = false
    private var toolNoticeWork: DispatchWorkItem?

    struct FileInfo: Equatable {
        var exists: Bool
        var detail: String
    }

    static let limit = 60
    private var iconCache: [URL: NSImage] = [:]
    /// 每个文件在不在、大小。只在放进来、打开页面时读，界面重绘时直接用。
    @Published private(set) var infos: [URL: FileInfo] = [:]
    private var confirmWork: DispatchWorkItem?

    static var fileURL: URL? {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?
            .appendingPathComponent("io.github.daozai.mac", isDirectory: true).appendingPathComponent("shelf.json")
    }

    func start() {
        guard let url = Self.fileURL, let data = try? Data(contentsOf: url),
              let paths = try? JSONDecoder().decode([String].self, from: data) else { return }
        items = Self.deduplicated(paths.map { URL(fileURLWithPath: $0) })
        refreshInfo()
    }

    func info(_ url: URL) -> FileInfo {
        infos[url] ?? FileInfo(exists: true, detail: "")
    }

    func refreshInfo() {
        var next: [URL: FileInfo] = [:]
        for url in items { next[url] = Self.readInfo(url) }
        if next != infos { infos = next }
    }

    /// 放进来：跳过不存在的和已经在架上的。返回实际新增的数量。
    @discardableResult
    func add(_ urls: [URL]) -> Int {
        let existing = Set(items.map { $0.standardizedFileURL })
        let fresh = Self.deduplicated(urls.map { $0.standardizedFileURL }).filter {
            !existing.contains($0) && FileManager.default.fileExists(atPath: $0.path)
        }
        guard !fresh.isEmpty else { return 0 }
        for url in fresh { infos[url] = Self.readInfo(url) }
        items.append(contentsOf: fresh)
        if items.count > Self.limit { items.removeFirst(items.count - Self.limit) }
        recent.formUnion(fresh)
        save()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { [weak self] in
            MainActor.assumeIsolated { self?.recent.subtract(fresh) }
        }
        return fresh.count
    }

    func remove(_ url: URL) {
        items.removeAll { $0 == url }
        selected.remove(url)
        iconCache[url] = nil
        infos[url] = nil
        save()
    }

    func toggleSelect(_ url: URL) {
        if selected.contains(url) {
            selected.remove(url)
        } else if items.contains(url) {
            selected.insert(url)
        }
    }

    func clearSelection() {
        if !selected.isEmpty { selected.removeAll() }
    }

    func selectAll() {
        selected = Set(items)
    }

    /// 拖动某个文件时决定实际批量拖出的文件清单：若它在已选集合中，按架上顺序拖出全部已选且仍存在的文件。
    func orderedSelection(primary: URL) -> [URL] {
        guard selected.contains(primary) else { return [primary] }
        let ordered = items.filter { selected.contains($0) && info($0).exists }
        return ordered.isEmpty ? [primary] : ordered
    }

    func move(_ url: URL, offset: Int) {
        guard let index = items.firstIndex(of: url) else { return }
        let target = min(max(index + offset, 0), items.count - 1)
        guard target != index else { return }
        let moved = items.remove(at: index)
        items.insert(moved, at: target)
        save()
    }

    func moveToFront(_ url: URL) {
        guard let index = items.firstIndex(of: url), index > 0 else { return }
        let moved = items.remove(at: index)
        items.insert(moved, at: 0)
        save()
    }

    func reorder(moving source: URL, before target: URL) {
        let s = source.standardizedFileURL
        let t = target.standardizedFileURL
        guard s != t,
              let fromIndex = items.firstIndex(where: { $0.standardizedFileURL == s }),
              let toIndex = items.firstIndex(where: { $0.standardizedFileURL == t }) else { return }
        let moved = items.remove(at: fromIndex)
        items.insert(moved, at: toIndex)
        save()
    }

    /// 第一次点只进入确认状态，3 秒内再点一次才清空（文件本身不动）。
    func clearTapped() {
        if confirmingClear {
            confirmWork?.cancel()
            confirmingClear = false
            items.removeAll()
            selected.removeAll()
            iconCache.removeAll()
            save()
            return
        }
        confirmingClear = true
        let work = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated { self?.confirmingClear = false }
        }
        confirmWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 3, execute: work)
    }

    func clearAll() {
        items.removeAll()
        selected.removeAll()
        iconCache.removeAll()
        save()
    }

    // MARK: - 原生实用工具箱

    private func showToolNotice(_ text: String, isError: Bool = false) {
        toolNoticeWork?.cancel()
        toolNotice = text
        toolNoticeIsError = isError
        let work = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated { self?.toolNotice = nil }
        }
        toolNoticeWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 5, execute: work)
    }

    /// 工具默认作用对象：有指定文件用指定文件，否则有选中用选中集合，再否则用架上全部有效文件。
    func toolTargets(primary: URL? = nil) -> [URL] {
        if let primary {
            return selected.contains(primary) ? orderedSelection(primary: primary) : [primary]
        }
        if !selected.isEmpty {
            return items.filter { selected.contains($0) && info($0).exists }
        }
        return items.filter { info($0).exists }
    }

    func runCompressImages(primary: URL? = nil) {
        let images = ShelfTools.classify(urls: toolTargets(primary: primary)).images
        guard !images.isEmpty else { showToolNotice("请先选择或放入图片", isError: true); return }
        guard !isProcessingTool else { return }
        isProcessingTool = true
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let result = Result { try ShelfTools.compressImages(images) }
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard let self else { return }
                    self.isProcessingTool = false
                    switch result {
                    case .success(let value):
                        self.add(value.outputs)
                        self.showToolNotice(value.summary)
                    case .failure(let error):
                        self.showToolNotice(error.localizedDescription, isError: true)
                    }
                }
            }
        }
    }

    func runStitchImages(primary: URL? = nil) {
        let images = ShelfTools.classify(urls: toolTargets(primary: primary)).images
        guard images.count >= 2 else { showToolNotice("拼长图至少需要 2 张图片", isError: true); return }
        guard !isProcessingTool else { return }
        isProcessingTool = true
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let result = Result { try ShelfTools.stitchImages(images) }
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard let self else { return }
                    self.isProcessingTool = false
                    switch result {
                    case .success(let value):
                        self.add([value.output])
                        self.showToolNotice(value.summary)
                    case .failure(let error):
                        self.showToolNotice(error.localizedDescription, isError: true)
                    }
                }
            }
        }
    }

    func runArchiveZIP(primary: URL? = nil) {
        let targets = toolTargets(primary: primary)
        guard !targets.isEmpty else { showToolNotice("没有可打包的文件", isError: true); return }
        guard !isProcessingTool else { return }
        isProcessingTool = true
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let result = Result { try ShelfTools.archiveZIP(targets) }
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard let self else { return }
                    self.isProcessingTool = false
                    switch result {
                    case .success(let value):
                        self.add([value.output])
                        self.showToolNotice(value.summary)
                    case .failure(let error):
                        self.showToolNotice(error.localizedDescription, isError: true)
                    }
                }
            }
        }
    }

    func runOCRCopy(primary: URL? = nil) {
        let images = ShelfTools.classify(urls: toolTargets(primary: primary)).images
        guard !images.isEmpty else { showToolNotice("请先选择或放入图片", isError: true); return }
        guard !isProcessingTool else { return }
        isProcessingTool = true
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let result = Result { try ShelfTools.recognizeText(in: images) }
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard let self else { return }
                    self.isProcessingTool = false
                    switch result {
                    case .success(let text):
                        guard !text.isEmpty else {
                            self.showToolNotice("图片中未识别到文字", isError: true)
                            return
                        }
                        let pb = NSPasteboard.general
                        pb.clearContents()
                        pb.setString(text, forType: .string)
                        self.showToolNotice("已识别 \(text.count) 字并复制到剪贴板")
                    case .failure(let error):
                        self.showToolNotice(error.localizedDescription, isError: true)
                    }
                }
            }
        }
    }

    func runOCRExtractTodos(todos: TodoStore, primary: URL? = nil) {
        let images = ShelfTools.classify(urls: toolTargets(primary: primary)).images
        guard !images.isEmpty else { showToolNotice("请先选择或放入截图", isError: true); return }
        guard !isProcessingTool else { return }
        isProcessingTool = true
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let result = Result { try ShelfTools.recognizeText(in: images) }
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard let self else { return }
                    self.isProcessingTool = false
                    switch result {
                    case .success(let text):
                        let lines = ShelfTools.extractTodoLines(from: text)
                        guard !lines.isEmpty else {
                            self.showToolNotice("未提取到有效待办条目", isError: true)
                            return
                        }
                        for line in lines.reversed() { todos.add(line) }
                        self.showToolNotice("已从截图提取 \(lines.count) 条待办")
                    case .failure(let error):
                        self.showToolNotice(error.localizedDescription, isError: true)
                    }
                }
            }
        }
    }

    func runExtractPDF(primary: URL? = nil) {
        let pdfs = ShelfTools.classify(urls: toolTargets(primary: primary)).pdfs
        guard !pdfs.isEmpty else { showToolNotice("请先选择或放入 PDF", isError: true); return }
        guard !isProcessingTool else { return }
        isProcessingTool = true
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let result = Result { try ShelfTools.extractPDFText(pdfs) }
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard let self else { return }
                    self.isProcessingTool = false
                    switch result {
                    case .success(let value):
                        let pb = NSPasteboard.general
                        pb.clearContents()
                        pb.setString(value.text, forType: .string)
                        self.add([value.output])
                        self.showToolNotice(value.summary)
                    case .failure(let error):
                        self.showToolNotice(error.localizedDescription, isError: true)
                    }
                }
            }
        }
    }

    // MARK: - 文件信息


    func icon(_ url: URL) -> NSImage {
        if let cached = iconCache[url] { return cached }
        let icon = NSWorkspace.shared.icon(forFile: url.path)
        iconCache[url] = icon
        return icon
    }

    /// 名称下面那一行：大小、文件夹，或「已移动或删除」。
    static func readInfo(_ url: URL) -> FileInfo {
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory) else { return FileInfo(exists: false, detail: "已移动或删除") }
        if isDirectory.boolValue {
            return FileInfo(exists: true, detail: url.pathExtension == "app" ? "应用" : "文件夹")
        }
        let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
        return FileInfo(exists: true, detail: ByteCountFormatter.string(fromByteCount: Int64(size), countStyle: .file))
    }

    // MARK: - 操作

    func open(_ url: URL) { NSWorkspace.shared.open(url) }

    func reveal(_ url: URL) { NSWorkspace.shared.activateFileViewerSelecting([url]) }

    func copyPath(_ url: URL) {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(url.path, forType: .string)
    }

    /// 从电脑选择文件放进来。
    func chooseFiles() {
        NSApp.activate()
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = true
        panel.canChooseFiles = true
        panel.message = "选择要放进置物架的文件（只记位置，不复制文件）"
        panel.prompt = "放进置物架"
        guard panel.runModal() == .OK else { return }
        add(panel.urls)
    }

    // MARK: - 保存

    static func deduplicated(_ urls: [URL]) -> [URL] {
        var seen = Set<String>()
        return urls.filter { seen.insert($0.standardizedFileURL.path).inserted }
    }

    private func save() {
        guard let url = Self.fileURL else { return }
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        if let data = try? JSONEncoder().encode(items.map { $0.path }) { try? data.write(to: url, options: .atomic) }
    }
}
