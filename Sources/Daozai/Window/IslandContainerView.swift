import AppKit

/// 小岛窗口的根视图：承载 SwiftUI 内容，并接住从访达拖来的文件。
///
/// 用 AppKit 的拖放而不是 SwiftUI 的 onDrop：SwiftUI 在拖动的每一次移动里都会重新计算放置目标，
/// 岛体展开、形变时还会短暂丢失目标，表现为卡顿和来回进出。这里只在进入、离开、松手时各通知一次，
/// 也不要求系统在鼠标不动时反复询问。
final class IslandContainerView: NSView {
    weak var model: IslandModel?
    private var accepting = false

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        registerForDraggedTypes([.fileURL])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    private static let fileOptions: [NSPasteboard.ReadingOptionKey: Any] = [.urlReadingFileURLsOnly: true]

    private func hasFiles(_ info: NSDraggingInfo) -> Bool {
        info.draggingPasteboard.canReadObject(forClasses: [NSURL.self], options: Self.fileOptions)
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        accepting = hasFiles(sender)
        guard accepting else { return [] }
        model?.filesDragEntered()
        return .copy
    }

    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        accepting ? .copy : []
    }

    override func wantsPeriodicDraggingUpdates() -> Bool { false }

    override func draggingExited(_ sender: NSDraggingInfo?) {
        guard accepting else { return }
        accepting = false
        model?.filesDragExited()
    }

    override func prepareForDragOperation(_ sender: NSDraggingInfo) -> Bool { accepting }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        accepting = false
        let urls = (sender.draggingPasteboard.readObjects(forClasses: [NSURL.self], options: Self.fileOptions) as? [URL]) ?? []
        guard !urls.isEmpty else {
            model?.filesDragExited()
            return false
        }
        model?.filesDropped(urls)
        return true
    }
}
