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
        iconCache[url] = nil
        infos[url] = nil
        save()
    }

    /// 第一次点只进入确认状态，3 秒内再点一次才清空（文件本身不动）。
    func clearTapped() {
        if confirmingClear {
            confirmWork?.cancel()
            confirmingClear = false
            items.removeAll()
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
        iconCache.removeAll()
        save()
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
